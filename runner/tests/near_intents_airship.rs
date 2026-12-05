use anyhow::Result;
use std::collections::HashMap;
use std::path::Path;
use wasmtime::{Caller, Engine, Linker, Module, Store};

#[derive(Default)]
struct StylusHost {
    args: Vec<u8>,
    result: Vec<u8>,
}

fn call_stylus(selector: u32, u64_args: &[u64]) -> Result<u64> {
    let engine = Engine::default();
    let module = Module::from_file(&engine, Path::new("../build/stylus_intent_policy.wasm"))?;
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
    linker.func_wrap("vm_hooks", "storage_load_bytes32", |_: Caller<'_, StylusHost>, _: i32, _: i32| {})?;
    linker.func_wrap("vm_hooks", "storage_cache_bytes32", |_: Caller<'_, StylusHost>, _: i32, _: i32| {})?;
    linker.func_wrap("vm_hooks", "storage_flush_cache", |_: Caller<'_, StylusHost>, _: i32| {})?;
    linker.func_wrap("vm_hooks", "msg_sender", |_: Caller<'_, StylusHost>, _: i32| {})?;
    linker.func_wrap("vm_hooks", "msg_value", |_: Caller<'_, StylusHost>, _: i32| {})?;
    linker.func_wrap("vm_hooks", "block_timestamp", |_: Caller<'_, StylusHost>| -> i64 { 0 })?;
    linker.func_wrap("vm_hooks", "native_keccak256", |_: Caller<'_, StylusHost>, _: i32, _: i32, _: i32| {})?;
    linker.func_wrap("vm_hooks", "emit_log", |_: Caller<'_, StylusHost>, _: i32, _: i32, _: i32| {})?;
    linker.func_wrap(
        "vm_hooks",
        "call_contract",
        |_: Caller<'_, StylusHost>, _: i32, _: i32, _: i32, _: i32, _: i64, _: i32| -> i32 { 0 },
    )?;
    linker.func_wrap(
        "vm_hooks",
        "read_return_data",
        |_: Caller<'_, StylusHost>, _: i32, _: i32, _: i32| -> i32 { 0 },
    )?;

    let mut cd = selector.to_be_bytes().to_vec();
    for &v in u64_args {
        let mut word = [0u8; 32];
        word[24..32].copy_from_slice(&v.to_be_bytes());
        cd.extend_from_slice(&word);
    }
    let cd_len = cd.len() as i32;
    let mut store = Store::new(&engine, StylusHost { args: cd, ..Default::default() });
    let inst = linker.instantiate(&mut store, &module)?;
    let entry = inst.get_typed_func::<i32, i32>(&mut store, "user_entrypoint")?;
    let status = entry.call(&mut store, cd_len)?;
    assert_eq!(status, 0);
    let res = &store.data().result;
    assert_eq!(res.len(), 32);
    Ok(u64::from_be_bytes(res[24..32].try_into().unwrap()))
}

#[derive(Default)]
struct NearHost {
    input: Vec<u8>,
    registers: HashMap<u64, Vec<u8>>,
    ret: Vec<u8>,
}

fn call_near(fn_name: &str, u64_args: &[u64]) -> Result<u64> {
    let engine = Engine::default();
    let module = Module::from_file(&engine, Path::new("../build/near_intent_policy.wasm"))?;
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

    let mut args = Vec::with_capacity(u64_args.len() * 8);
    for &v in u64_args {
        args.extend_from_slice(&v.to_le_bytes());
    }
    let mut store = Store::new(&engine, NearHost { input: args, ..Default::default() });
    let inst = linker.instantiate(&mut store, &module)?;
    let f = inst.get_typed_func::<(), ()>(&mut store, fn_name)?;
    f.call(&mut store, ())?;
    Ok(u64::from_le_bytes(store.data().ret[0..8].try_into().unwrap()))
}

fn assert_dual_chain_parity(selector: u32, near_fn: &str, args: &[u64], expected: u64) -> Result<()> {
    let near_out = call_near(near_fn, args)?;
    let stylus_out = call_stylus(selector, args)?;
    assert_eq!(near_out, expected, "NEAR {near_fn}({args:?}) mismatch");
    assert_eq!(stylus_out, expected, "Stylus 0x{selector:08x}({args:?}) mismatch");
    assert_eq!(near_out, stylus_out, "Cross-chain parity mismatch for {near_fn}");
    Ok(())
}

#[test]
fn test_verify_swap_intent_near_and_stylus_parity() -> Result<()> {
    // Valid swap intent: minOut=1000, actualOut=1050, deadline=2000, now=1900, fee=30bps, maxFee=50bps
    assert_dual_chain_parity(0x1e410001, "verify_swap_intent", &[1000, 1050, 2000, 1900, 30, 50], 1)?;
    // Expired intent: deadline < nowTs
    assert_dual_chain_parity(0x1e410001, "verify_swap_intent", &[1000, 1050, 1800, 1900, 30, 50], 0)?;
    // Slippage breach: actualOut < minOut
    assert_dual_chain_parity(0x1e410001, "verify_swap_intent", &[1000, 999, 2000, 1900, 30, 50], 0)?;
    // Excessive solver fee: feeBps > maxFeeBps
    assert_dual_chain_parity(0x1e410001, "verify_swap_intent", &[1000, 1050, 2000, 1900, 51, 50], 0)?;
    // Invalid maxFeeBps > 10000
    assert_dual_chain_parity(0x1e410001, "verify_swap_intent", &[1000, 1050, 2000, 1900, 50, 10001], 0)?;
    Ok(())
}

#[test]
fn test_can_sign_mpc_tx_near_and_stylus_parity() -> Result<()> {
    // Chain ID 42161 (Arbitrum One)
    // Valid MPC signing request: dst=42161, allowed=42161, amt=500, maxTx=1000, dailyUsed=2000, dailyLimit=5000, paused=0
    assert_dual_chain_parity(0x1e410002, "can_sign_mpc_tx", &[42161, 42161, 500, 1000, 2000, 5000, 0], 1)?;
    // Kill-switch paused -> MUST reject (0)
    assert_dual_chain_parity(0x1e410002, "can_sign_mpc_tx", &[42161, 42161, 500, 1000, 2000, 5000, 1], 0)?;
    // Wrong destination chain (Ethereum mainnet 1 != Arbitrum 42161) -> MUST reject (0)
    assert_dual_chain_parity(0x1e410002, "can_sign_mpc_tx", &[1, 42161, 500, 1000, 2000, 5000, 0], 0)?;
    // Per-tx cap exceeded: 1001 > 1000 -> MUST reject (0)
    assert_dual_chain_parity(0x1e410002, "can_sign_mpc_tx", &[42161, 42161, 1001, 1000, 2000, 5000, 0], 0)?;
    // Daily cap exceeded: 4500 + 600 = 5100 > 5000 -> MUST reject (0)
    assert_dual_chain_parity(0x1e410002, "can_sign_mpc_tx", &[42161, 42161, 600, 1000, 4500, 5000, 0], 0)?;
    // Overflow guard: u64::MAX - 10 + 100 wraps -> MUST reject (0)
    assert_dual_chain_parity(
        0x1e410002,
        "can_sign_mpc_tx",
        &[42161, 42161, 100, 1000, u64::MAX - 10, u64::MAX, 0],
        0,
    )?;
    Ok(())
}

#[test]
fn test_solver_fee_and_net_payout_conservation() -> Result<()> {
    // 100_000 at 30 bps (0.30%) -> fee = 300, net = 99_700
    assert_dual_chain_parity(0x1e410003, "solver_fee_amount", &[100_000, 30], 300)?;
    assert_dual_chain_parity(0x1e410004, "solver_net_payout", &[100_000, 30], 99_700)?;
    // Clamped >10000 bps -> fee = actualOut, net = 0
    assert_dual_chain_parity(0x1e410003, "solver_fee_amount", &[50_000, 15_000], 50_000)?;
    assert_dual_chain_parity(0x1e410004, "solver_net_payout", &[50_000, 15_000], 0)?;
    Ok(())
}
