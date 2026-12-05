use anyhow::Result;
use std::collections::HashMap;
use std::path::Path;
use tiny_keccak::{Hasher, Keccak};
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

#[derive(Default, Clone)]
struct MpcPromiseCall {
    receiver: String,
    method: String,
    args: String,
    gas: u64,
    returned: bool,
}

#[derive(Default)]
struct StatefulNearHost {
    predecessor: String,
    timestamp_ns: u64,
    input: Vec<u8>,
    registers: HashMap<u64, Vec<u8>>,
    storage: HashMap<Vec<u8>, Vec<u8>>,
    ret: Vec<u8>,
    promises: Vec<MpcPromiseCall>,
}

fn call_mpc_guard(
    host: &mut StatefulNearHost,
    predecessor: &str,
    method: &str,
    input: Vec<u8>,
) -> Result<()> {
    let engine = Engine::default();
    let module = Module::from_file(&engine, Path::new("../build/near_mpc_guard.wasm"))?;
    let mut linker = Linker::<StatefulNearHost>::new(&engine);

    linker.func_wrap("env", "input", |mut c: Caller<'_, StatefulNearHost>, reg: i64| {
        let data = c.data().input.clone();
        c.data_mut().registers.insert(reg as u64, data);
    })?;
    linker.func_wrap("env", "read_register", |mut c: Caller<'_, StatefulNearHost>, reg: i64, ptr: i64| {
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        let data = c.data().registers.get(&(reg as u64)).cloned().unwrap_or_default();
        mem.write(&mut c, ptr as usize, &data).unwrap();
    })?;
    linker.func_wrap("env", "value_return", |mut c: Caller<'_, StatefulNearHost>, len: i64, ptr: i64| {
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        let mut buf = vec![0u8; len as usize];
        mem.read(&c, ptr as usize, &mut buf).unwrap();
        c.data_mut().ret = buf;
    })?;
    linker.func_wrap("env", "storage_read", |mut c: Caller<'_, StatefulNearHost>, klen: i64, kptr: i64, reg: i64| -> i64 {
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        let mut key = vec![0u8; klen as usize];
        mem.read(&c, kptr as usize, &mut key).unwrap();
        if let Some(val) = c.data().storage.get(&key).cloned() {
            c.data_mut().registers.insert(reg as u64, val);
            1
        } else {
            0
        }
    })?;
    linker.func_wrap("env", "storage_write", |mut c: Caller<'_, StatefulNearHost>, klen: i64, kptr: i64, vlen: i64, vptr: i64, _evict: i64| -> i64 {
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        let mut key = vec![0u8; klen as usize];
        let mut val = vec![0u8; vlen as usize];
        mem.read(&c, kptr as usize, &mut key).unwrap();
        mem.read(&c, vptr as usize, &mut val).unwrap();
        let existed = c.data_mut().storage.insert(key, val).is_some();
        if existed { 1 } else { 0 }
    })?;
    linker.func_wrap("env", "storage_has_key", |mut c: Caller<'_, StatefulNearHost>, klen: i64, kptr: i64| -> i64 {
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        let mut key = vec![0u8; klen as usize];
        mem.read(&c, kptr as usize, &mut key).unwrap();
        if c.data().storage.contains_key(&key) { 1 } else { 0 }
    })?;
    linker.func_wrap("env", "predecessor_account_id", |mut c: Caller<'_, StatefulNearHost>, reg: i64| {
        let pred = c.data().predecessor.as_bytes().to_vec();
        c.data_mut().registers.insert(reg as u64, pred);
    })?;
    linker.func_wrap("env", "register_len", |c: Caller<'_, StatefulNearHost>, reg: i64| -> i64 {
        c.data().registers.get(&(reg as u64)).map(|v| v.len() as i64).unwrap_or(-1)
    })?;
    linker.func_wrap("env", "block_timestamp", |c: Caller<'_, StatefulNearHost>| -> i64 {
        c.data().timestamp_ns as i64
    })?;
    linker.func_wrap("env", "keccak256", |mut c: Caller<'_, StatefulNearHost>, len: i64, ptr: i64, reg: i64| {
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        let mut buf = vec![0u8; len as usize];
        mem.read(&c, ptr as usize, &mut buf).unwrap();
        let mut h = Keccak::v256();
        let mut digest = [0u8; 32];
        h.update(&buf);
        h.finalize(&mut digest);
        c.data_mut().registers.insert(reg as u64, digest.to_vec());
    })?;
    linker.func_wrap("env", "panic_utf8", |_: Caller<'_, StatefulNearHost>, _: i64, _: i64| {})?;
    linker.func_wrap("env", "promise_batch_create", |mut c: Caller<'_, StatefulNearHost>, alen: i64, aptr: i64| -> i64 {
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        let mut buf = vec![0u8; alen as usize];
        mem.read(&c, aptr as usize, &mut buf).unwrap();
        let receiver = String::from_utf8_lossy(&buf).to_string();
        let id = c.data().promises.len() as i64;
        c.data_mut().promises.push(MpcPromiseCall { receiver, ..Default::default() });
        id
    })?;
    linker.func_wrap(
        "env",
        "promise_batch_action_function_call",
        |mut c: Caller<'_, StatefulNearHost>, pid: i64, mlen: i64, mptr: i64, arglen: i64, argptr: i64, _amtptr: i64, gas: i64| {
            let mem = c.get_export("memory").unwrap().into_memory().unwrap();
            let mut mbuf = vec![0u8; mlen as usize];
            let mut abuf = vec![0u8; arglen as usize];
            mem.read(&c, mptr as usize, &mut mbuf).unwrap();
            mem.read(&c, argptr as usize, &mut abuf).unwrap();
            let p = &mut c.data_mut().promises[pid as usize];
            p.method = String::from_utf8_lossy(&mbuf).to_string();
            p.args = String::from_utf8_lossy(&abuf).to_string();
            p.gas = gas as u64;
        },
    )?;
    linker.func_wrap("env", "promise_return", |mut c: Caller<'_, StatefulNearHost>, pid: i64| {
        c.data_mut().promises[pid as usize].returned = true;
    })?;

    let mut tmp = StatefulNearHost {
        predecessor: predecessor.to_string(),
        timestamp_ns: host.timestamp_ns,
        input,
        storage: host.storage.clone(),
        ..Default::default()
    };
    let mut store = Store::new(&engine, std::mem::take(&mut tmp));
    let inst = linker.instantiate(&mut store, &module)?;
    let f = inst.get_typed_func::<(), ()>(&mut store, method)?;
    let res = f.call(&mut store, ());
    let out = store.into_data();
    if res.is_ok() {
        host.storage = out.storage;
        host.ret = out.ret;
        host.promises.extend(out.promises);
    }
    res.map_err(|e| anyhow::anyhow!("{e}"))
}

#[test]
fn test_near_mpc_guard_v1_signer_cpi() -> Result<()> {
    let mut host = StatefulNearHost {
        timestamp_ns: 1_700_000_000_000_000_000, // t = 1.7B sec
        ..Default::default()
    };

    // 1. Configure policy: Arbitrum One (42161), maxTx=1000, dailyLimit=2500, signer="v1.signer-prod.testnet"
    let mut cfg = Vec::new();
    cfg.extend_from_slice(&42161u64.to_le_bytes());
    cfg.extend_from_slice(&1000u64.to_le_bytes());
    cfg.extend_from_slice(&2500u64.to_le_bytes());
    cfg.extend_from_slice(b"v1.signer-prod.testnet");
    call_mpc_guard(&mut host, "owner.testnet", "configure_policy", cfg)?;
    assert_eq!(u64::from_le_bytes(host.ret[0..8].try_into().unwrap()), 1);

    // 2. Valid MPC request (dst=42161, amount=900) -> dispatches promise_batch to v1.signer-prod.testnet.sign
    let payload1 = r#"{"request":{"payload":[1,2,3],"path":"arb-vault","key_version":0}}"#;
    let mut req1 = Vec::new();
    req1.extend_from_slice(&42161u64.to_le_bytes());
    req1.extend_from_slice(&900u64.to_le_bytes());
    req1.extend_from_slice(payload1.as_bytes());
    call_mpc_guard(&mut host, "solver.testnet", "request_mpc_signature", req1.clone())?;
    assert_eq!(host.promises.len(), 1);
    assert_eq!(host.promises[0].receiver, "v1.signer-prod.testnet");
    assert_eq!(host.promises[0].method, "sign");
    assert_eq!(host.promises[0].args, payload1);
    assert_eq!(host.promises[0].gas, 150_000_000_000_000);
    assert!(host.promises[0].returned);

    // 2b. Replay of EXACT same payload1 -> MUST panic & emit 0 new promises
    assert!(call_mpc_guard(&mut host, "solver.testnet", "request_mpc_signature", req1).is_err());
    assert_eq!(host.promises.len(), 1);

    call_mpc_guard(&mut host, "any.testnet", "get_daily_used", vec![])?;
    assert_eq!(u64::from_le_bytes(host.ret[0..8].try_into().unwrap()), 900);

    // 3. Second valid request with distinct payload2 (amount=800 -> dailyUsed=1700 <= 2500)
    let payload2 = r#"{"request":{"payload":[4,5,6],"path":"arb-vault","key_version":0}}"#;
    let mut req2 = Vec::new();
    req2.extend_from_slice(&42161u64.to_le_bytes());
    req2.extend_from_slice(&800u64.to_le_bytes());
    req2.extend_from_slice(payload2.as_bytes());
    call_mpc_guard(&mut host, "solver.testnet", "request_mpc_signature", req2)?;
    assert_eq!(host.promises.len(), 2);

    // 4. Daily cap exceeded (1700 + 900 = 2600 > 2500) -> MUST panic & emit 0 new promises
    let payload3 = r#"{"request":{"payload":[7,8,9],"path":"arb-vault","key_version":0}}"#;
    let mut req_over = Vec::new();
    req_over.extend_from_slice(&42161u64.to_le_bytes());
    req_over.extend_from_slice(&900u64.to_le_bytes());
    req_over.extend_from_slice(payload3.as_bytes());
    assert!(call_mpc_guard(&mut host, "solver.testnet", "request_mpc_signature", req_over.clone()).is_err());
    assert_eq!(host.promises.len(), 2);

    // 4b. Auto-rolling 24h window: advance block_timestamp by 86400s -> daily_used auto-resets to 0, req_over succeeds!
    host.timestamp_ns += 86_400 * 1_000_000_000;
    call_mpc_guard(&mut host, "solver.testnet", "request_mpc_signature", req_over)?;
    assert_eq!(host.promises.len(), 3);
    call_mpc_guard(&mut host, "any.testnet", "get_daily_used", vec![])?;
    assert_eq!(u64::from_le_bytes(host.ret[0..8].try_into().unwrap()), 900);

    // 5. Wrong chain (Ethereum mainnet 1 != 42161) -> MUST panic
    let payload4 = r#"{"request":{"payload":[10,11,12],"path":"arb-vault","key_version":0}}"#;
    let mut req_chain = Vec::new();
    req_chain.extend_from_slice(&1u64.to_le_bytes());
    req_chain.extend_from_slice(&100u64.to_le_bytes());
    req_chain.extend_from_slice(payload4.as_bytes());
    assert!(call_mpc_guard(&mut host, "solver.testnet", "request_mpc_signature", req_chain).is_err());
    assert_eq!(host.promises.len(), 3);

    // 6. Unauthorized pause attempt -> MUST panic
    assert!(call_mpc_guard(&mut host, "attacker.testnet", "set_paused", 1u64.to_le_bytes().to_vec()).is_err());

    // 7. Admin pauses kill-switch -> valid request now rejected
    call_mpc_guard(&mut host, "owner.testnet", "set_paused", 1u64.to_le_bytes().to_vec())?;
    let payload5 = r#"{"request":{"payload":[13,14,15],"path":"arb-vault","key_version":0}}"#;
    let mut req_small = Vec::new();
    req_small.extend_from_slice(&42161u64.to_le_bytes());
    req_small.extend_from_slice(&100u64.to_le_bytes());
    req_small.extend_from_slice(payload5.as_bytes());
    assert!(call_mpc_guard(&mut host, "solver.testnet", "request_mpc_signature", req_small.clone()).is_err());
    assert_eq!(host.promises.len(), 3);

    // 8. Admin unpauses + resets daily_used -> request succeeds again
    call_mpc_guard(&mut host, "owner.testnet", "set_paused", 0u64.to_le_bytes().to_vec())?;
    call_mpc_guard(&mut host, "owner.testnet", "reset_daily_used", vec![])?;
    call_mpc_guard(&mut host, "solver.testnet", "request_mpc_signature", req_small)?;
    assert_eq!(host.promises.len(), 4);
    call_mpc_guard(&mut host, "any.testnet", "get_daily_used", vec![])?;
    assert_eq!(u64::from_le_bytes(host.ret[0..8].try_into().unwrap()), 100);

    // 9. Multi-domain ECDSA (domain=0) & EdDSA (domain=1, e.g. Solana/Stellar chain 501)
    let mut dom_cfg = Vec::new();
    dom_cfg.extend_from_slice(&501u64.to_le_bytes()); // allowed_eddsa_chain_id = 501
    dom_cfg.extend_from_slice(&3u64.to_le_bytes());   // mask = 0b11 (ECDSA + EdDSA enabled)
    call_mpc_guard(&mut host, "owner.testnet", "configure_domains", dom_cfg)?;

    let eddsa_payload = r#"{"request":{"payload":[99,98,97],"path":"sol-vault","domain_id":1}}"#;
    let mut req_eddsa = Vec::new();
    req_eddsa.extend_from_slice(&501u64.to_le_bytes()); // dstChainId = 501
    req_eddsa.extend_from_slice(&1u64.to_le_bytes());   // domainId = 1 (Ed25519)
    req_eddsa.extend_from_slice(&200u64.to_le_bytes()); // amount = 200
    req_eddsa.extend_from_slice(eddsa_payload.as_bytes());
    call_mpc_guard(&mut host, "solver.testnet", "request_mpc_domain_signature", req_eddsa)?;
    assert_eq!(host.promises.len(), 5);
    assert_eq!(host.promises[4].args, eddsa_payload);

    // 9b. Cross-domain chain confusion MUST reject (Arbitrum 42161 requested on EdDSA domain 1)
    let mut req_cross = Vec::new();
    req_cross.extend_from_slice(&42161u64.to_le_bytes());
    req_cross.extend_from_slice(&1u64.to_le_bytes());
    req_cross.extend_from_slice(&50u64.to_le_bytes());
    req_cross.extend_from_slice(b"{}");
    assert!(call_mpc_guard(&mut host, "solver.testnet", "request_mpc_domain_signature", req_cross).is_err());
    Ok(())
}

#[test]
fn test_live_near_mpc_ed25519_signature_via_lean_ed25519_wasm() -> Result<()> {
    // Live NEAR Testnet TX: 3xkySHxo9S1pYvrw3tY3fdjLqm5mxaWcfdBXwF83TuFC (v1.signer-prod.testnet, domain_id=1)
    // Derived Ed25519 pubkey: ed25519:9JFpT6NNFdHDSaXXw9tghrgpPPZi2dnpeWEvizfS92Jd
    let pubkey: [u8; 32] = [
        0x7b, 0x77, 0x39, 0x71, 0xbd, 0x26, 0xa8, 0x31, 0x33, 0x99, 0x16, 0x87, 0xf2, 0xc3, 0xa6, 0x11,
        0x85, 0x5c, 0xa2, 0x17, 0x7c, 0x5b, 0x41, 0x7d, 0xdf, 0xd8, 0x5d, 0x9c, 0xec, 0xf2, 0x15, 0x9f,
    ];
    // Actually decode from base58 directly at runtime for exactness:
    let b58 = "9JFpT6NNFdHDSaXXw9tghrgpPPZi2dnpeWEvizfS92Jd";
    let alph = b"123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz";
    let mut num = [0u8; 32];
    for ch in b58.bytes() {
        let mut carry = alph.iter().position(|&x| x == ch).unwrap() as u32;
        for b in num.iter_mut().rev() {
            let v = (*b as u32) * 58 + carry;
            *b = (v & 0xff) as u8;
            carry = v >> 8;
        }
    }
    let _ = pubkey;
    let sig: [u8; 64] = [
        30, 220, 6, 172, 107, 14, 98, 254, 160, 85, 14, 56, 73, 54, 157, 196,
        117, 151, 64, 250, 32, 114, 103, 123, 100, 119, 44, 119, 189, 147, 200, 75,
        210, 183, 200, 187, 223, 67, 142, 132, 151, 32, 78, 20, 192, 126, 144, 97,
        226, 215, 249, 35, 226, 212, 50, 101, 246, 154, 89, 245, 212, 156, 11, 0,
    ];
    let msg: [u8; 32] = [
        198, 244, 183, 62, 2, 226, 147, 142, 30, 28, 128, 86, 211, 177, 179, 32,
        0, 219, 24, 213, 177, 147, 180, 151, 50, 219, 253, 112, 135, 115, 12, 225,
    ];

    let mut cd = 0xed255195u32.to_be_bytes().to_vec();
    cd.extend_from_slice(&num);
    cd.extend_from_slice(&sig);
    cd.extend_from_slice(&msg);

    let engine = Engine::default();
    let module = Module::from_file(&engine, Path::new("../build/ed25519_precompile.wasm"))?;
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
    linker.func_wrap("vm_hooks", "call_contract", |_: Caller<'_, StylusHost>, _: i32, _: i32, _: i32, _: i32, _: i64, _: i32| -> i32 { 0 })?;
    linker.func_wrap("vm_hooks", "read_return_data", |_: Caller<'_, StylusHost>, _: i32, _: i32, _: i32| -> i32 { 0 })?;

    let cd_len = cd.len() as i32;
    let mut store = Store::new(&engine, StylusHost { args: cd, ..Default::default() });
    let inst = linker.instantiate(&mut store, &module)?;
    let entry = inst.get_typed_func::<i32, i32>(&mut store, "user_entrypoint")?;
    assert_eq!(entry.call(&mut store, cd_len)?, 0);
    let verified = u64::from_be_bytes(store.data().result[24..32].try_into().unwrap());
    assert_eq!(verified, 1, "Live NEAR MPC Ed25519 signature MUST verify on Lean ed25519_precompile.wasm!");
    Ok(())
}
