use anyhow::Result;
use std::path::Path;
use wasmtime::{Caller, Engine, Linker, Module, Store};

#[derive(Default)]
struct Host {
    args: Vec<u8>,
    result: Vec<u8>,
}

fn call_perps(sel: u32, args: &[u64]) -> Result<u64> {
    let engine = Engine::default();
    let module = Module::from_file(&engine, Path::new("../build/perps_risk_engine.wasm"))?;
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
        let mut word = [0u8; 32];
        word[24..32].copy_from_slice(&a.to_be_bytes());
        calldata.extend_from_slice(&word);
    }

    let mut store = Store::new(&engine, Host { args: calldata.clone(), result: Vec::new() });
    let instance = linker.instantiate(&mut store, &module)?;
    let entry = instance.get_typed_func::<i32, i32>(&mut store, "user_entrypoint")?;
    let status = entry.call(&mut store, calldata.len() as i32)?;
    anyhow::ensure!(status == 0, "perps_risk_engine returned status {status}");
    let out = &store.data().result;
    assert_eq!(out.len(), 32);
    Ok(u64::from_be_bytes(out[24..32].try_into().unwrap()))
}

fn ref_mul_div_down(a: u64, b: u64, c: u64) -> u64 {
    ((a as u128 * b as u128) / c as u128) as u64
}
fn ref_mul_div_up(a: u64, b: u64, c: u64) -> u64 {
    ((a as u128 * b as u128 + c as u128 - 1) / c as u128) as u64
}

#[test]
fn kit2_perps_solvency_and_clob_matching() -> Result<()> {
    // 1. Long 10 ETH @ $2000 (price_scale=1e6), collateral = $2000 (10x leverage), mark = $2100 -> equity = $3000
    assert_eq!(call_perps(0x90010001, &[2_000, 10, 2_000_000_000, 2_100_000_000, 1])?, 3_000);
    // Long drops to $1850 -> loss = $1500 -> equity = $500; notional = $18,500; 5% MMR (500 bps) = $925 -> liquidatable!
    assert_eq!(call_perps(0x90010001, &[2_000, 10, 2_000_000_000, 1_850_000_000, 1])?, 500);
    assert_eq!(call_perps(0x90010002, &[2_000, 10, 2_000_000_000, 1_850_000_000, 1, 500])?, 1);
    // Healthy at mark = $2000 (equity = $2000 >= $1000 MMR) -> NOT liquidatable
    assert_eq!(call_perps(0x90010002, &[2_000, 10, 2_000_000_000, 2_000_000_000, 1, 500])?, 0);
    // Bad debt floor: Long drops to $1500 (loss $5000 > $2000 collateral) -> equity floors at 0 (no underflow!)
    assert_eq!(call_perps(0x90010001, &[2_000, 10, 2_000_000_000, 1_500_000_000, 1])?, 0);

    // 2. maxWithdrawable clamped by collateral & IMR (10% = 1000 bps)
    // Mark = $2100: equity = $3000, notional = $21,000, IMR = $2100 -> excess = $900 <= collateral ($2000) -> 900
    assert_eq!(call_perps(0x90010003, &[2_000, 10, 2_000_000_000, 2_100_000_000, 1, 1_000])?, 900);
    // Huge unrealized profit: mark = $2500 -> equity = $7000, IMR = $2500 -> excess = $4500 > collateral ($2000) -> clamped to $2000!
    assert_eq!(call_perps(0x90010003, &[2_000, 10, 2_000_000_000, 2_500_000_000, 1, 1_000])?, 2_000);

    // 3. CLOB price-crossing matching
    // Buy limit 2050 crosses ask 2000: min(50, 30) = 30
    assert_eq!(call_perps(0x90010004, &[50, 30, 2050, 2000, 1])?, 30);
    // Buy limit 1999 does NOT cross ask 2000 -> 0
    assert_eq!(call_perps(0x90010004, &[50, 30, 1999, 2000, 1])?, 0);
    // Sell limit 1950 crosses bid 2000: min(25, 40) = 25
    assert_eq!(call_perps(0x90010004, &[25, 40, 1950, 2000, 0])?, 25);
    // Sell limit 2001 does NOT cross bid 2000 -> 0
    assert_eq!(call_perps(0x90010004, &[25, 40, 2001, 2000, 0])?, 0);

    // 4. Liquidation penalty capped at remaining equity
    assert_eq!(call_perps(0x90010005, &[20_000, 250, 500])?, 500); // 2.5% of 20k = 500 <= 500
    assert_eq!(call_perps(0x90010005, &[20_000, 250, 120])?, 120); // capped at equity=120!

    // 5. Differential fuzz (200 deterministic pseudo-random cases)
    let mut seed: u64 = 0xCAFE_BABE_1337_0001;
    let mut next = || {
        seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        seed
    };
    for _ in 0..200 {
        let coll = next() % 100_000;
        let size = (next() % 500) + 1;
        let entry = ((next() % 5_000) + 100) * 1_000_000;
        let mark = ((next() % 5_000) + 100) * 1_000_000;
        let is_long = next() % 2;
        let mmr = (next() % 1_000) + 50;
        let eq = call_perps(0x90010001, &[coll, size, entry, mark, is_long])?;
        let expected_eq = if is_long != 0 {
            if mark >= entry { coll + ref_mul_div_down(size, mark - entry, 1_000_000) }
            else { coll.saturating_sub(ref_mul_div_up(size, entry - mark, 1_000_000)) }
        } else {
            if entry >= mark { coll + ref_mul_div_down(size, entry - mark, 1_000_000) }
            else { coll.saturating_sub(ref_mul_div_up(size, mark - entry, 1_000_000)) }
        };
        assert_eq!(eq, expected_eq);
        let max_w = call_perps(0x90010003, &[coll, size, entry, mark, is_long, mmr])?;
        assert!(max_w <= coll);
    }
    Ok(())
}
