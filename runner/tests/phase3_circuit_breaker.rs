use std::collections::BTreeMap;
use std::path::PathBuf;
use tiny_keccak::{Hasher, Keccak};
use wasmtime::{Caller, Config, Engine, Linker, Module, Store};

struct HostState {
    calldata: Vec<u8>,
    return_data: Vec<u8>,
    storage: BTreeMap<[u8; 32], [u8; 32]>,
    storage_cache: BTreeMap<[u8; 32], [u8; 32]>,
    sender: [u8; 20],
    timestamp: i64,
}

fn read_mem(caller: &mut Caller<'_, HostState>, ptr: i32, len: usize) -> Vec<u8> {
    let mem = caller.get_export("memory").unwrap().into_memory().unwrap();
    let start = ptr as usize;
    mem.data(&*caller)[start..start + len].to_vec()
}

fn write_mem(caller: &mut Caller<'_, HostState>, ptr: i32, bytes: &[u8]) {
    let mem = caller.get_export("memory").unwrap().into_memory().unwrap();
    let start = ptr as usize;
    mem.data_mut(caller)[start..start + bytes.len()].copy_from_slice(bytes);
}

fn setup_linker(engine: &Engine) -> Linker<HostState> {
    let mut linker = Linker::new(engine);
    linker.func_wrap("vm_hooks", "read_args", |mut c: Caller<'_, HostState>, dest: i32| {
        let data = c.data().calldata.clone();
        write_mem(&mut c, dest, &data);
    }).unwrap();
    linker.func_wrap("vm_hooks", "write_result", |mut c: Caller<'_, HostState>, ptr: i32, len: i32| {
        let data = read_mem(&mut c, ptr, len as usize);
        c.data_mut().return_data = data;
    }).unwrap();
    linker.func_wrap("vm_hooks", "storage_load_bytes32", |mut c: Caller<'_, HostState>, k_ptr: i32, d_ptr: i32| {
        let kb = read_mem(&mut c, k_ptr, 32);
        let mut key = [0u8; 32];
        key.copy_from_slice(&kb);
        let val = c.data().storage_cache.get(&key)
            .or_else(|| c.data().storage.get(&key))
            .copied()
            .unwrap_or([0u8; 32]);
        write_mem(&mut c, d_ptr, &val);
    }).unwrap();
    linker.func_wrap("vm_hooks", "storage_cache_bytes32", |mut c: Caller<'_, HostState>, k_ptr: i32, v_ptr: i32| {
        let kb = read_mem(&mut c, k_ptr, 32);
        let vb = read_mem(&mut c, v_ptr, 32);
        let (mut k, mut v) = ([0u8; 32], [0u8; 32]);
        k.copy_from_slice(&kb);
        v.copy_from_slice(&vb);
        c.data_mut().storage_cache.insert(k, v);
    }).unwrap();
    linker.func_wrap("vm_hooks", "storage_flush_cache", |mut c: Caller<'_, HostState>, clear: i32| {
        let h = c.data_mut();
        let entries: Vec<_> = h.storage_cache.iter().map(|(k, v)| (*k, *v)).collect();
        for (k, v) in entries {
            h.storage.insert(k, v);
        }
        if clear != 0 {
            h.storage_cache.clear();
        }
    }).unwrap();
    linker.func_wrap("vm_hooks", "msg_sender", |mut c: Caller<'_, HostState>, dest: i32| {
        let s = c.data().sender;
        write_mem(&mut c, dest, &s);
    }).unwrap();
    linker.func_wrap("vm_hooks", "msg_value", |_: Caller<'_, HostState>, _: i32| {}).unwrap();
    linker.func_wrap("vm_hooks", "block_timestamp", |c: Caller<'_, HostState>| -> i64 {
        c.data().timestamp
    }).unwrap();
    linker.func_wrap("vm_hooks", "native_keccak256", |mut c: Caller<'_, HostState>, b_ptr: i32, len: i32, out_ptr: i32| {
        let input = read_mem(&mut c, b_ptr, len as usize);
        let mut hasher = Keccak::v256();
        let mut out = [0u8; 32];
        hasher.update(&input);
        hasher.finalize(&mut out);
        write_mem(&mut c, out_ptr, &out);
    }).unwrap();
    linker.func_wrap("vm_hooks", "emit_log", |_: Caller<'_, HostState>, _: i32, _: i32, _: i32| {}).unwrap();
    linker
}

fn enc_u64_word(v: u64) -> [u8; 32] {
    let mut w = [0u8; 32];
    w[24..32].copy_from_slice(&v.to_be_bytes());
    w
}

fn call_tx(
    engine: &Engine,
    module: &Module,
    linker: &Linker<HostState>,
    storage: &mut BTreeMap<[u8; 32], [u8; 32]>,
    sender: [u8; 20],
    timestamp: i64,
    selector: u32,
    words: &[[u8; 32]],
) -> (i32, Vec<u8>, u64) {
    let mut calldata = selector.to_be_bytes().to_vec();
    for w in words {
        calldata.extend_from_slice(w);
    }
    let len = calldata.len() as i32;
    let mut store = Store::new(
        engine,
        HostState {
            calldata,
            return_data: Vec::new(),
            storage: storage.clone(),
            storage_cache: BTreeMap::new(),
            sender,
            timestamp,
        },
    );
    store.set_fuel(10_000_000).unwrap();
    let inst = linker.instantiate(&mut store, module).unwrap();
    let entry = inst.get_typed_func::<i32, i32>(&mut store, "user_entrypoint").unwrap();
    let status = entry.call(&mut store, len).unwrap();
    let fuel = 10_000_000 - store.get_fuel().unwrap();
    if status == 0 {
        // Commit state only on non-reverting execution
        let h = store.data_mut();
        for (k, v) in &h.storage_cache {
            h.storage.insert(*k, *v);
        }
        *storage = h.storage.clone();
    }
    (status, store.data().return_data.clone(), fuel)
}

fn decode_u64(ret: &[u8]) -> u64 {
    assert_eq!(ret.len(), 32);
    let mut b = [0u8; 8];
    b.copy_from_slice(&ret[24..32]);
    u64::from_be_bytes(b)
}

#[test]
fn adversarial_circuit_breaker_trace() {
    run_trace("../build/circuit_breaker.wasm");
}

#[test]
fn adversarial_circuit_breaker_lcnf_trace() {
    run_trace("../build/circuit_breaker_lcnf.wasm");
}

fn run_trace(rel_path: &str) {
    let wasm_path = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join(rel_path);
    let mut config = Config::new();
    config.consume_fuel(true);
    let engine = Engine::new(&config).unwrap();
    let module = Module::from_file(&engine, &wasm_path).unwrap();
    let linker = setup_linker(&engine);

    let mut storage = BTreeMap::new();
    let admin = [0xAA; 20];
    let attacker = [0xBB; 20];

    // Selectors
    let sel_mint = 0x1a2b3c4d;
    let sel_outflow = 0x2b3c4d5e;
    let sel_pause = 0x3c4d5e6f;
    let sel_unpause = 0x3f4ba83a;
    let sel_set_limits = 0x4d5e6f70;
    let sel_supply = 0x5e6f7081;
    let sel_is_paused = 0xb187bd26;
    let sel_rem_cap = 0x6f708192;

    // 1. Admin initializes limits: cap=1000, windowLimit=300, windowDuration=3600
    let (st, _, f1) = call_tx(&engine, &module, &linker, &mut storage, admin, 1000, sel_set_limits, &[
        enc_u64_word(1000), enc_u64_word(300), enc_u64_word(3600),
    ]);
    assert_eq!(st, 0);

    // 2. Non-admin cannot change limits
    let (st, _, _) = call_tx(&engine, &module, &linker, &mut storage, attacker, 1000, sel_set_limits, &[
        enc_u64_word(999999), enc_u64_word(999999), enc_u64_word(1),
    ]);
    assert_ne!(st, 0, "attacker must not overwrite limits");

    // 3. Mint 600 with nonce=1 -> succeeds
    let (st, _, f2) = call_tx(&engine, &module, &linker, &mut storage, admin, 1000, sel_mint, &[
        enc_u64_word(1), enc_u64_word(600),
    ]);
    assert_eq!(st, 0);

    // 4. Replay attack with nonce=1 -> reverts
    let (st, _, _) = call_tx(&engine, &module, &linker, &mut storage, admin, 1000, sel_mint, &[
        enc_u64_word(1), enc_u64_word(100),
    ]);
    assert_ne!(st, 0, "replay nonce must revert");

    // 5. Cap breach: mint 500 (600 + 500 > 1000) -> reverts
    let (st, _, _) = call_tx(&engine, &module, &linker, &mut storage, admin, 1000, sel_mint, &[
        enc_u64_word(2), enc_u64_word(500),
    ]);
    assert_ne!(st, 0, "supplyCap breach must revert");

    // Verify globalSupply == 600
    let (st, ret, _) = call_tx(&engine, &module, &linker, &mut storage, admin, 1000, sel_supply, &[]);
    assert_eq!(st, 0);
    assert_eq!(decode_u64(&ret), 600);

    // 6. Outflow 200 at t=1000 -> succeeds, remainingWindowCapacity == 100
    let (st, _, f3) = call_tx(&engine, &module, &linker, &mut storage, admin, 1000, sel_outflow, &[
        enc_u64_word(3), enc_u64_word(200),
    ]);
    assert_eq!(st, 0);
    let (_, ret, _) = call_tx(&engine, &module, &linker, &mut storage, admin, 1000, sel_rem_cap, &[]);
    assert_eq!(decode_u64(&ret), 100);

    // 7. Window limit breach: outflow 150 at t=1500 (200 + 150 > 300) -> reverts
    let (st, _, _) = call_tx(&engine, &module, &linker, &mut storage, admin, 1500, sel_outflow, &[
        enc_u64_word(4), enc_u64_word(150),
    ]);
    assert_ne!(st, 0, "windowLimit breach must revert");

    // 8. Window rollover at t=5000 (>= 1000 + 3600): outflow 150 succeeds!
    let (st, _, _) = call_tx(&engine, &module, &linker, &mut storage, admin, 5000, sel_outflow, &[
        enc_u64_word(4), enc_u64_word(150),
    ]);
    assert_eq!(st, 0, "outflow after window rollover must succeed");
    let (_, ret, _) = call_tx(&engine, &module, &linker, &mut storage, admin, 5000, sel_supply, &[]);
    assert_eq!(decode_u64(&ret), 250);

    // 9. Emergency pause by attacker reverts; by admin succeeds
    let (st, _, _) = call_tx(&engine, &module, &linker, &mut storage, attacker, 5000, sel_pause, &[]);
    assert_ne!(st, 0);
    let (st, _, _) = call_tx(&engine, &module, &linker, &mut storage, admin, 5000, sel_pause, &[]);
    assert_eq!(st, 0);
    let (_, ret, _) = call_tx(&engine, &module, &linker, &mut storage, admin, 5000, sel_is_paused, &[]);
    assert_eq!(decode_u64(&ret), 1);

    // 10. Mint & outflow revert while paused
    let (st, _, _) = call_tx(&engine, &module, &linker, &mut storage, admin, 5000, sel_mint, &[
        enc_u64_word(5), enc_u64_word(10),
    ]);
    assert_ne!(st, 0, "mint must revert while paused");
    let (st, _, _) = call_tx(&engine, &module, &linker, &mut storage, admin, 5000, sel_outflow, &[
        enc_u64_word(6), enc_u64_word(10),
    ]);
    assert_ne!(st, 0, "outflow must revert while paused");

    // 11. Unpause by admin succeeds
    let (st, _, _) = call_tx(&engine, &module, &linker, &mut storage, admin, 5000, sel_unpause, &[]);
    assert_eq!(st, 0);
    let (_, ret, _) = call_tx(&engine, &module, &linker, &mut storage, admin, 5000, sel_is_paused, &[]);
    assert_eq!(decode_u64(&ret), 0);

    println!("CircuitBreaker: all 11 adversarial trace assertions passed (fuel: setLimits={}, mint={}, outflow={})", f1, f2, f3);
}
