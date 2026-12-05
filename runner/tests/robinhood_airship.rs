use anyhow::Result;
use std::path::Path;
use wasmtime::{Caller, Engine, Linker, Module, Store};

#[derive(Default)]
struct Host {
    args: Vec<u8>,
    result: Vec<u8>,
}

fn call_guard(sel: u32, args: &[u64]) -> Result<u64> {
    let engine = Engine::default();
    let module = Module::from_file(&engine, Path::new("../build/robinhood_stock_guard.wasm"))?;
    let mut linker = Linker::<Host>::new(&engine);
    linker.func_wrap("vm_hooks", "read_args", |mut c: Caller<'_, Host>, dest: i32| {
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        let data = c.data().args.clone();
        mem.write(&mut c, dest as usize, &data).unwrap();
    })?;
    linker.func_wrap("vm_hooks", "write_result", |mut c: Caller<'_, Host>, ptr: i32, len: i32| {
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        let mut buf = vec![0u8; len as usize];
        mem.read(&c, ptr as usize, &mut buf).unwrap();
        c.data_mut().result = buf;
    })?;
    linker.func_wrap("vm_hooks", "storage_load_bytes32", |_: Caller<'_, Host>, _: i32, _: i32| {})?;
    linker.func_wrap("vm_hooks", "storage_cache_bytes32", |_: Caller<'_, Host>, _: i32, _: i32| {})?;
    linker.func_wrap("vm_hooks", "storage_flush_cache", |_: Caller<'_, Host>, _: i32| {})?;
    linker.func_wrap("vm_hooks", "msg_sender", |_: Caller<'_, Host>, _: i32| {})?;
    linker.func_wrap("vm_hooks", "msg_value", |_: Caller<'_, Host>, _: i32| {})?;
    linker.func_wrap("vm_hooks", "block_timestamp", |_: Caller<'_, Host>| -> i64 { 0 })?;
    linker.func_wrap("vm_hooks", "native_keccak256", |_: Caller<'_, Host>, _: i32, _: i32, _: i32| {})?;
    linker.func_wrap("vm_hooks", "emit_log", |_: Caller<'_, Host>, _: i32, _: i32, _: i32| {})?;

    let mut calldata = sel.to_be_bytes().to_vec();
    for &a in args {
        let mut w = [0u8; 32];
        w[24..32].copy_from_slice(&a.to_be_bytes());
        calldata.extend_from_slice(&w);
    }
    let mut store = Store::new(&engine, Host { args: calldata.clone(), result: Vec::new() });
    let inst = linker.instantiate(&mut store, &module)?;
    let entry = inst.get_typed_func::<i32, i32>(&mut store, "user_entrypoint")?;
    let st = entry.call(&mut store, calldata.len() as i32)?;
    anyhow::ensure!(st == 0, "robinhood_stock_guard returned status {st}");
    Ok(u64::from_be_bytes(store.data().result[24..32].try_into().unwrap()))
}

#[test]
fn robinhood_airship_stock_guard_end_to_end() -> Result<()> {
    // 1. 1:1 Custodial Reserve Backing & Market Halt (`canMintStock`, 0x70b10001)
    assert_eq!(call_guard(0x70b10001, &[100_000, 50_000, 200_000, 0])?, 1); // within custody
    assert_eq!(call_guard(0x70b10001, &[100_000, 150_000, 200_000, 0])?, 0); // exceeds custody!
    assert_eq!(call_guard(0x70b10001, &[100_000, 1, 200_000, 1])?, 0); // market halted!

    // 2. Chainlink Oracle Freshness + 10% LULD Price Band (`checkOraclePrice`, 0x70b10002)
    // NVDA $140 -> $145 (3.57% move <= 10%), 60s old <= 300s maxStale -> OK
    assert_eq!(call_guard(0x70b10002, &[145_000_000, 140_000_000, 1_000, 1_060, 300, 1_000])?, 1);
    // Stale feed (400s old > 300s) -> REJECTED
    assert_eq!(call_guard(0x70b10002, &[145_000_000, 140_000_000, 1_000, 1_400, 300, 1_000])?, 0);
    // Flash spike ($140 -> $160 = 14.2% > 10% LULD band) -> REJECTED
    assert_eq!(call_guard(0x70b10002, &[160_000_000, 140_000_000, 1_000, 1_060, 300, 1_000])?, 0);

    // 3. Tokenized Stock Collateral Haircut LTV (`maxBorrowableAgainstStock`, 0x70b10003)
    // 100 shares @ $140 = $14,000 collateral * 60% LTV = $8,400 max borrow
    assert_eq!(call_guard(0x70b10003, &[100, 140_000_000, 6_000, 0])?, 8_400);
    // Market halted -> $0 borrowable
    assert_eq!(call_guard(0x70b10003, &[100, 140_000_000, 6_000, 1])?, 0);

    // 4. Pro-Rata Dividend Payout (`dividendPayout`, 0x70b10004)
    // User owns 250 / 1000 shares of a $10,000 dividend pool -> $2,500
    assert_eq!(call_guard(0x70b10004, &[250, 10_000, 1_000])?, 2_500);
    // Rounding down prevents pool insolvency: 1 / 3 of 100 -> 33 (3 * 33 = 99 <= 100)
    assert_eq!(call_guard(0x70b10004, &[1, 100, 3])?, 33);

    // 5. Corporate Action 10-for-1 NVDA Stock Split (`applyStockSplit`, 0x70b10005)
    assert_eq!(call_guard(0x70b10005, &[15, 10, 1])?, 150);
    // 1-for-5 reverse split
    assert_eq!(call_guard(0x70b10005, &[17, 1, 5])?, 3);
    Ok(())
}
