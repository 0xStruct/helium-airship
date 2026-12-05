use anyhow::Result;
use std::collections::HashMap;
use std::path::Path;
use tiny_keccak::{Hasher, Keccak};
use wasmtime::{Caller, Engine, Linker, Module, Store};

#[derive(Default)]
struct StylusHost {
    args: Vec<u8>,
    result: Vec<u8>,
    storage: HashMap<[u8; 32], [u8; 32]>,
    sender: [u8; 20],
    timestamp: i64,
    last_return: Vec<u8>,
    /// Optional CPI dispatch registry: 20-byte address -> wasm path
    cpi_targets: HashMap<[u8; 20], String>,
}

fn call_stylus_with_host(wasm_path: &str, host: StylusHost) -> Result<(i32, StylusHost)> {
    let engine = Engine::default();
    let module = Module::from_file(&engine, Path::new(wasm_path))?;
    let mut linker = Linker::<StylusHost>::new(&engine);
    linker.func_wrap("vm_hooks", "read_args", |mut c: Caller<'_, StylusHost>, dest: i32| {
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        let data = c.data().args.clone();
        mem.write(&mut c, dest as usize, &data).unwrap();
    })?;
    linker.func_wrap("vm_hooks", "write_result", |mut c: Caller<'_, StylusHost>, ptr: i32, len: i32| {
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        let mut buf = vec![0u8; len as usize];
        mem.read(&c, ptr as usize, &mut buf).unwrap();
        c.data_mut().result = buf;
    })?;
    linker.func_wrap("vm_hooks", "storage_load_bytes32", |mut c: Caller<'_, StylusHost>, kptr: i32, vptr: i32| {
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        let mut k = [0u8; 32];
        mem.read(&c, kptr as usize, &mut k).unwrap();
        let v = *c.data().storage.get(&k).unwrap_or(&[0u8; 32]);
        mem.write(&mut c, vptr as usize, &v).unwrap();
    })?;
    linker.func_wrap("vm_hooks", "storage_cache_bytes32", |mut c: Caller<'_, StylusHost>, kptr: i32, vptr: i32| {
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        let mut k = [0u8; 32];
        let mut v = [0u8; 32];
        mem.read(&c, kptr as usize, &mut k).unwrap();
        mem.read(&c, vptr as usize, &mut v).unwrap();
        c.data_mut().storage.insert(k, v);
    })?;
    linker.func_wrap("vm_hooks", "storage_flush_cache", |_: Caller<'_, StylusHost>, _: i32| {})?;
    linker.func_wrap("vm_hooks", "msg_sender", |mut c: Caller<'_, StylusHost>, ptr: i32| {
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        let s = c.data().sender;
        mem.write(&mut c, ptr as usize, &s).unwrap();
    })?;
    linker.func_wrap("vm_hooks", "msg_value", |_: Caller<'_, StylusHost>, _: i32| {})?;
    linker.func_wrap("vm_hooks", "block_timestamp", |c: Caller<'_, StylusHost>| -> i64 { c.data().timestamp })?;
    linker.func_wrap("vm_hooks", "native_keccak256", |mut c: Caller<'_, StylusHost>, ptr: i32, len: i32, out: i32| {
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        let mut buf = vec![0u8; len as usize];
        mem.read(&c, ptr as usize, &mut buf).unwrap();
        let mut h = Keccak::v256();
        let mut digest = [0u8; 32];
        h.update(&buf);
        h.finalize(&mut digest);
        mem.write(&mut c, out as usize, &digest).unwrap();
    })?;
    linker.func_wrap("vm_hooks", "emit_log", |_: Caller<'_, StylusHost>, _: i32, _: i32, _: i32| {})?;
    // Cross-Contract Call (CPI) hooks!
    linker.func_wrap(
        "vm_hooks",
        "call_contract",
        |mut c: Caller<'_, StylusHost>,
         target_ptr: i32,
         cd_ptr: i32,
         cd_len: i32,
         _val_ptr: i32,
         _gas: i64,
         ret_len_ptr: i32|
         -> i32 {
            let mem = c.get_export("memory").unwrap().into_memory().unwrap();
            let mut target = [0u8; 20];
            mem.read(&c, target_ptr as usize, &mut target).unwrap();
            let mut cd = vec![0u8; cd_len as usize];
            mem.read(&c, cd_ptr as usize, &mut cd).unwrap();
            let target_wasm = match c.data().cpi_targets.get(&target) {
                Some(p) => p.clone(),
                None => return 1,
            };
            let sub_host = StylusHost { args: cd, ..Default::default() };
            let (status, out_host) = call_stylus_with_host(&target_wasm, sub_host).unwrap();
            let ret_len = out_host.result.len() as u32;
            c.data_mut().last_return = out_host.result;
            mem.write(&mut c, ret_len_ptr as usize, &ret_len.to_le_bytes()).unwrap();
            status
        },
    )?;
    linker.func_wrap(
        "vm_hooks",
        "read_return_data",
        |mut c: Caller<'_, StylusHost>, dest: i32, offset: i32, size: i32| -> i32 {
            let mem = c.get_export("memory").unwrap().into_memory().unwrap();
            let slice = c.data().last_return[offset as usize..(offset + size) as usize].to_vec();
            mem.write(&mut c, dest as usize, &slice).unwrap();
            size
        },
    )?;

    let args_len = host.args.len() as i32;
    let mut store = Store::new(&engine, host);
    let instance = linker.instantiate(&mut store, &module)?;
    let entry = instance.get_typed_func::<i32, i32>(&mut store, "user_entrypoint")?;
    let status = entry.call(&mut store, args_len)?;
    Ok((status, store.into_data()))
}

#[test]
fn scenario_a_stylus_cpi_router_calls_ed25519_precompile() -> Result<()> {
    // Target address for Ed25519 precompile
    let ed_addr = [0xEDu8; 20];
    let mut inner_cd = 0xed255193u32.to_be_bytes().to_vec();
    for w in [
        "0385f9db80ba84f62ea4d379b1819e81be73e5a831963f4182329ae6bc4a09e2",
        "4b7425c41d9912b5f9c15d4e545068eb296fa583bcc092a543e98b304e55e4bf",
        "64c2456540d8b57ab7341be88737310e9122efb77ea911523679fe3edc6ba8d6",
        "6f467d17fc26454a1151bbe78da064b2bfcbb16258f0d39ea234592532707a55",
        "0072ee25a58394e514d7419e7a7bcbdfebf55c13214e22d54e49d93900c40252",
        "0a3b1f2c4d5e6f8091a2b3c4d5e6f70787116635e8a935a42921fe0c4b2e2b8d",
    ] {
        inner_cd.extend_from_slice(&hex::decode(w)?);
    }

    let mut router_cd = ed_addr.to_vec();
    router_cd.extend_from_slice(&inner_cd);

    let mut host = StylusHost { args: router_cd, ..Default::default() };
    host.cpi_targets.insert(ed_addr, "../build/ed25519_precompile.wasm".to_string());

    let (status, out_host) = call_stylus_with_host("../build/stylus_cpi_router.wasm", host)?;
    assert_eq!(status, 0);
    assert_eq!(out_host.result.len(), 32);
    let verified = u64::from_be_bytes(out_host.result[24..32].try_into().unwrap());
    assert_eq!(verified, 1, "Stylus CPI call_contract -> ed25519_precompile must return 1");
    Ok(())
}

#[derive(Default)]
struct NearHost {
    input: Vec<u8>,
    registers: HashMap<u64, Vec<u8>>,
    ret: Vec<u8>,
}

fn call_near_swap(amount_in: u64, res_in: u64, res_out: u64, fee_bps: u64) -> Result<u64> {
    let engine = Engine::default();
    let module = Module::from_file(&engine, Path::new("../build/near_math.wasm"))?;
    let mut linker = Linker::<NearHost>::new(&engine);
    linker.func_wrap("env", "input", |mut c: Caller<'_, NearHost>, reg: i64| {
        let data = c.data().input.clone();
        c.data_mut().registers.insert(reg as u64, data);
    })?;
    linker.func_wrap("env", "read_register", |mut c: Caller<'_, NearHost>, reg: i64, ptr: i64| {
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        let data = c.data().registers.get(&(reg as u64)).cloned().unwrap_or_default();
        mem.write(&mut c, ptr as usize, &data).unwrap();
    })?;
    linker.func_wrap("env", "value_return", |mut c: Caller<'_, NearHost>, len: i64, ptr: i64| {
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        let mut buf = vec![0u8; len as usize];
        mem.read(&c, ptr as usize, &mut buf).unwrap();
        c.data_mut().ret = buf;
    })?;
    linker.func_wrap("env", "storage_read", |_: Caller<'_, NearHost>, _: i64, _: i64, _: i64| -> i64 { 0 })?;
    linker.func_wrap("env", "storage_write", |_: Caller<'_, NearHost>, _: i64, _: i64, _: i64, _: i64, _: i64| -> i64 { 0 })?;
    linker.func_wrap("env", "storage_has_key", |_: Caller<'_, NearHost>, _: i64, _: i64| -> i64 { 0 })?;
    linker.func_wrap("env", "predecessor_account_id", |_: Caller<'_, NearHost>, _: i64| {})?;
    linker.func_wrap("env", "register_len", |_: Caller<'_, NearHost>, _: i64| -> i64 { 0 })?;
    linker.func_wrap("env", "block_timestamp", |_: Caller<'_, NearHost>| -> i64 { 0 })?;
    linker.func_wrap("env", "keccak256", |_: Caller<'_, NearHost>, _: i64, _: i64, _: i64| {})?;
    linker.func_wrap("env", "panic_utf8", |_: Caller<'_, NearHost>, _: i64, _: i64| {})?;

    let mut args = Vec::with_capacity(32);
    for v in [amount_in, res_in, res_out, fee_bps] {
        args.extend_from_slice(&v.to_le_bytes());
    }
    let mut store = Store::new(&engine, NearHost { input: args, ..Default::default() });
    let instance = linker.instantiate(&mut store, &module)?;
    let f = instance.get_typed_func::<(), ()>(&mut store, "get_amount_out")?;
    f.call(&mut store, ())?;
    Ok(u64::from_le_bytes(store.data().ret[0..8].try_into().unwrap()))
}

#[test]
fn scenario_b_four_chain_bit_exact_intent_quote_parity() -> Result<()> {
    let engine = Engine::default();
    let pure_mod = Module::from_file(&engine, Path::new("../build/helium_pure.wasm"))?;
    let mut pure_store = Store::new(&engine, ());
    let pure_inst = wasmtime::Instance::new(&mut pure_store, &pure_mod, &[])?;
    let pure_swap = pure_inst.get_typed_func::<(i64, i64, i64, i64), i64>(&mut pure_store, "getAmountOut")?;

    let soro_mod = Module::from_file(&engine, Path::new("../build/soroban_math.wasm"))?;
    let mut soro_store = Store::new(&engine, ());
    let soro_inst = wasmtime::Instance::new(&mut soro_store, &soro_mod, &[])?;
    let soro_swap = soro_inst.get_typed_func::<(i64, i64, i64, i64), i64>(&mut soro_store, "get_amount_out")?;

    let cases = [
        (1_000u64, 100_000u64, 100_000u64, 30u64),
        (50_000, 1_000_000, 2_500_000, 5),
        (123_456, 9_876_543, 4_321_000, 100),
        (1, 10_000, 10_000, 0),
        (999_999, 50_000_000, 75_000_000, 30),
    ];

    for (ain, rin, rout, fee) in cases {
        // 1. Browser / Solver Pure WASM
        let q_pure = pure_swap.call(&mut pure_store, (ain as i64, rin as i64, rout as i64, fee as i64))? as u64;

        // 2. Arbitrum Stylus AMM WASM
        let mut cd = 0x054d50d4u32.to_be_bytes().to_vec();
        for v in [ain, rin, rout, fee] {
            let mut w = [0u8; 32];
            w[24..32].copy_from_slice(&v.to_be_bytes());
            cd.extend_from_slice(&w);
        }
        let (st, host) = call_stylus_with_host("../build/amm_math.wasm", StylusHost { args: cd, ..Default::default() })?;
        assert_eq!(st, 0);
        let q_stylus = u64::from_be_bytes(host.result[24..32].try_into().unwrap());

        // 3. NEAR Protocol WASM
        let q_near = call_near_swap(ain, rin, rout, fee)?;

        // 4. Stellar Soroban WASM (64-bit U64Small tagged Val: (v << 8) | 6)
        let enc = |v: u64| -> i64 { ((v << 8) | 6) as i64 };
        let q_soro_val = soro_swap.call(&mut soro_store, (enc(ain), enc(rin), enc(rout), enc(fee)))? as u64;
        assert_eq!(q_soro_val & 0xFF, 6);
        let q_soro = q_soro_val >> 8;

        assert_eq!(q_pure, q_stylus, "Pure WASM vs Stylus mismatch");
        assert_eq!(q_pure, q_near, "Pure WASM vs NEAR mismatch");
        assert_eq!(q_pure, q_soro, "Pure WASM vs Stellar Soroban mismatch");
    }
    Ok(())
}
