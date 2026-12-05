use std::collections::BTreeMap;
use std::path::PathBuf;
use tiny_keccak::{Hasher, Keccak};
use wasmtime::{Caller, Engine, Linker, Module, Store};

struct NearHost {
    input: Vec<u8>,
    registers: BTreeMap<u64, Vec<u8>>,
    storage: BTreeMap<Vec<u8>, Vec<u8>>,
    predecessor: String,
    timestamp_ns: i64,
    ret: Vec<u8>,
    panicked: bool,
}

fn near_linker(engine: &Engine) -> Linker<NearHost> {
    let mut linker = Linker::<NearHost>::new(engine);
    linker.func_wrap("env", "input", |mut c: Caller<'_, NearHost>, reg: i64| {
        let inp = c.data().input.clone();
        c.data_mut().registers.insert(reg as u64, inp);
    }).unwrap();
    linker.func_wrap("env", "read_register", |mut c: Caller<'_, NearHost>, reg: i64, ptr: i64| {
        let data = c.data().registers.get(&(reg as u64)).cloned().unwrap_or_default();
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        mem.data_mut(&mut c)[ptr as usize..ptr as usize + data.len()].copy_from_slice(&data);
    }).unwrap();
    linker.func_wrap("env", "register_len", |c: Caller<'_, NearHost>, reg: i64| -> i64 {
        c.data().registers.get(&(reg as u64)).map(|v| v.len() as i64).unwrap_or(-1)
    }).unwrap();
    linker.func_wrap("env", "value_return", |mut c: Caller<'_, NearHost>, len: i64, ptr: i64| {
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        let bytes = mem.data(&c)[ptr as usize..ptr as usize + len as usize].to_vec();
        c.data_mut().ret = bytes;
    }).unwrap();
    linker.func_wrap("env", "storage_read", |mut c: Caller<'_, NearHost>, klen: i64, kptr: i64, reg: i64| -> i64 {
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        let key = mem.data(&c)[kptr as usize..kptr as usize + klen as usize].to_vec();
        if let Some(val) = c.data().storage.get(&key).cloned() {
            c.data_mut().registers.insert(reg as u64, val);
            1
        } else {
            0
        }
    }).unwrap();
    linker.func_wrap("env", "storage_write", |mut c: Caller<'_, NearHost>, klen: i64, kptr: i64, vlen: i64, vptr: i64, _ev: i64| -> i64 {
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        let key = mem.data(&c)[kptr as usize..kptr as usize + klen as usize].to_vec();
        let val = mem.data(&c)[vptr as usize..vptr as usize + vlen as usize].to_vec();
        let existed = c.data_mut().storage.insert(key, val).is_some();
        if existed { 1 } else { 0 }
    }).unwrap();
    linker.func_wrap("env", "storage_has_key", |mut c: Caller<'_, NearHost>, klen: i64, kptr: i64| -> i64 {
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        let key = mem.data(&c)[kptr as usize..kptr as usize + klen as usize].to_vec();
        if c.data().storage.contains_key(&key) { 1 } else { 0 }
    }).unwrap();
    linker.func_wrap("env", "predecessor_account_id", |mut c: Caller<'_, NearHost>, reg: i64| {
        let pred = c.data().predecessor.as_bytes().to_vec();
        c.data_mut().registers.insert(reg as u64, pred);
    }).unwrap();
    linker.func_wrap("env", "block_timestamp", |c: Caller<'_, NearHost>| -> i64 {
        c.data().timestamp_ns
    }).unwrap();
    linker.func_wrap("env", "keccak256", |mut c: Caller<'_, NearHost>, len: i64, ptr: i64, reg: i64| {
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        let data = mem.data(&c)[ptr as usize..ptr as usize + len as usize].to_vec();
        let mut h = Keccak::v256();
        let mut out = [0u8; 32];
        h.update(&data);
        h.finalize(&mut out);
        c.data_mut().registers.insert(reg as u64, out.to_vec());
    }).unwrap();
    linker.func_wrap("env", "panic_utf8", |mut c: Caller<'_, NearHost>, _len: i64, _ptr: i64| {
        c.data_mut().panicked = true;
    }).unwrap();
    linker
}

fn call_near(
    engine: &Engine,
    module: &Module,
    linker: &Linker<NearHost>,
    storage: &mut BTreeMap<Vec<u8>, Vec<u8>>,
    predecessor: &str,
    timestamp_sec: u64,
    method: &str,
    input: Vec<u8>,
) -> Result<Vec<u8>, ()> {
    let mut store = Store::new(
        engine,
        NearHost {
            input,
            registers: BTreeMap::new(),
            storage: storage.clone(),
            predecessor: predecessor.to_string(),
            timestamp_ns: (timestamp_sec * 1_000_000_000) as i64,
            ret: Vec::new(),
            panicked: false,
        },
    );
    let inst = linker.instantiate(&mut store, module).unwrap();
    let f = inst.get_typed_func::<(), ()>(&mut store, method).unwrap();
    match f.call(&mut store, ()) {
        Ok(()) if !store.data().panicked => {
            *storage = store.data().storage.clone();
            Ok(store.data().ret.clone())
        }
        _ => Err(()),
    }
}

fn enc_nonce_amount(nonce: u64, amount: u64) -> Vec<u8> {
    let mut out = vec![0u8; 32];
    out[24..32].copy_from_slice(&nonce.to_be_bytes());
    out.extend_from_slice(&amount.to_le_bytes());
    out
}

fn dec_le_u64(b: &[u8]) -> u64 {
    u64::from_le_bytes(b.try_into().unwrap())
}

#[test]
fn near_stateful_circuit_breaker_and_bridge_conservation() {
    let wasm_path = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../build/near_circuit_breaker.wasm");
    let engine = Engine::default();
    let module = Module::from_file(&engine, &wasm_path).unwrap();
    let linker = near_linker(&engine);
    let mut storage = BTreeMap::new();

    // 1. Admin initializes limits: cap=1000, windowLimit=300, windowDuration=3600s
    let mut lim_in = Vec::new();
    for v in [1000u64, 300, 3600] { lim_in.extend_from_slice(&v.to_le_bytes()); }
    assert!(call_near(&engine, &module, &linker, &mut storage, "admin.near", 1000, "set_limits", lim_in.clone()).is_ok());

    // 2. Attacker cannot overwrite limits
    assert!(call_near(&engine, &module, &linker, &mut storage, "evil.near", 1000, "set_limits", lim_in).is_err());

    // 3. Mint 600 (nonce=1) -> supply == 600
    assert!(call_near(&engine, &module, &linker, &mut storage, "relayer.near", 1000, "check_and_record_mint", enc_nonce_amount(1, 600)).is_ok());
    assert_eq!(dec_le_u64(&call_near(&engine, &module, &linker, &mut storage, "any.near", 1000, "global_supply", vec![]).unwrap()), 600);

    // 4. Replay nonce=1 -> panics
    assert!(call_near(&engine, &module, &linker, &mut storage, "relayer.near", 1000, "check_and_record_mint", enc_nonce_amount(1, 100)).is_err());

    // 5. Cap breach (600 + 500 > 1000) -> panics
    assert!(call_near(&engine, &module, &linker, &mut storage, "relayer.near", 1000, "check_and_record_mint", enc_nonce_amount(2, 500)).is_err());

    // 6. Outflow 200 at t=1000 -> supply == 400, remainingWindowCapacity == 100
    assert!(call_near(&engine, &module, &linker, &mut storage, "relayer.near", 1000, "check_and_record_outflow", enc_nonce_amount(3, 200)).is_ok());
    assert_eq!(dec_le_u64(&call_near(&engine, &module, &linker, &mut storage, "any.near", 1000, "remaining_window_capacity", vec![]).unwrap()), 100);

    // 7. Window breach at t=1500 (200 + 150 > 300) -> panics
    assert!(call_near(&engine, &module, &linker, &mut storage, "relayer.near", 1500, "check_and_record_outflow", enc_nonce_amount(4, 150)).is_err());

    // 8. Window rollover at t=5000 (>= 1000 + 3600) -> succeeds! supply == 250
    assert!(call_near(&engine, &module, &linker, &mut storage, "relayer.near", 5000, "check_and_record_outflow", enc_nonce_amount(4, 150)).is_ok());
    assert_eq!(dec_le_u64(&call_near(&engine, &module, &linker, &mut storage, "any.near", 5000, "global_supply", vec![]).unwrap()), 250);

    // 9. Pause by attacker fails; by admin succeeds and blocks mint/outflow
    assert!(call_near(&engine, &module, &linker, &mut storage, "evil.near", 5000, "emergency_pause", vec![]).is_err());
    assert!(call_near(&engine, &module, &linker, &mut storage, "admin.near", 5000, "emergency_pause", vec![]).is_ok());
    assert_eq!(dec_le_u64(&call_near(&engine, &module, &linker, &mut storage, "any.near", 5000, "is_paused", vec![]).unwrap()), 1);
    assert!(call_near(&engine, &module, &linker, &mut storage, "relayer.near", 5000, "check_and_record_mint", enc_nonce_amount(5, 10)).is_err());

    // 10. Unpause by admin succeeds
    assert!(call_near(&engine, &module, &linker, &mut storage, "admin.near", 5000, "unpause", vec![]).is_ok());
    assert_eq!(dec_le_u64(&call_near(&engine, &module, &linker, &mut storage, "any.near", 5000, "is_paused", vec![]).unwrap()), 0);

    println!("NEAR stateful CircuitBreaker: all 10 adversarial trace assertions passed!");
}
