use std::path::PathBuf;
use wasmtime::{Caller, Engine, Instance, Linker, Module, Store};

const TAG_U64_SMALL: u64 = 6;

fn encode_soroban_u64_small(v: u64) -> i64 {
    ((v << 8) | TAG_U64_SMALL) as i64
}

fn decode_soroban_u64_small(val: i64) -> u64 {
    let raw = val as u64;
    assert_eq!(raw & 0xFF, TAG_U64_SMALL, "expected Soroban U64Small tag 6");
    raw >> 8
}

#[test]
fn verify_pure_browser_wasm_zero_imports() {
    let wasm_path = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../build/helium_pure.wasm");
    let engine = Engine::default();
    let module = Module::from_file(&engine, &wasm_path).unwrap();
    assert_eq!(module.imports().len(), 0, "Pure WASM must have zero host imports");

    let mut store = Store::new(&engine, ());
    let instance = Instance::new(&mut store, &module, &[]).unwrap();

    let convert = instance.get_typed_func::<(i64, i64, i64), i64>(&mut store, "convertToShares").unwrap();
    assert_eq!(convert.call(&mut store, (1000, 500, 1000)).unwrap() as u64, 1998);

    let swap = instance.get_typed_func::<(i64, i64, i64, i64), i64>(&mut store, "getAmountOut").unwrap();
    assert_eq!(swap.call(&mut store, (1000, 100_000, 100_000, 30)).unwrap() as u64, 987);

    let get_d = instance.get_typed_func::<(i64, i64, i64), i64>(&mut store, "getD").unwrap();
    assert_eq!(get_d.call(&mut store, (1_000_000, 1_000_000, 100)).unwrap() as u64, 2_000_000);

    let poseidon = instance.get_typed_func::<(i64, i64), i64>(&mut store, "poseidonHash2").unwrap();
    let h = poseidon.call(&mut store, (1, 2)).unwrap() as u64;
    assert_ne!(h, 0);
    println!("Pure/Browser WASM: all 4 zero-import exports verified (poseidonHash2(1,2)=0x{:x})", h);
}

#[test]
fn verify_soroban_val64_wasm_adapter() {
    let wasm_path = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../build/soroban_math.wasm");
    let engine = Engine::default();
    let module = Module::from_file(&engine, &wasm_path).unwrap();

    let mut store = Store::new(&engine, ());
    let instance = Instance::new(&mut store, &module, &[]).unwrap();

    let convert = instance.get_typed_func::<(i64, i64, i64), i64>(&mut store, "convert_to_shares").unwrap();
    let raw_shares = convert.call(&mut store, (
        encode_soroban_u64_small(1000),
        encode_soroban_u64_small(500),
        encode_soroban_u64_small(1000),
    )).unwrap();
    assert_eq!(decode_soroban_u64_small(raw_shares), 1998);

    let swap = instance.get_typed_func::<(i64, i64, i64, i64), i64>(&mut store, "get_amount_out").unwrap();
    let raw_out = swap.call(&mut store, (
        encode_soroban_u64_small(1000),
        encode_soroban_u64_small(100_000),
        encode_soroban_u64_small(100_000),
        encode_soroban_u64_small(30),
    )).unwrap();
    assert_eq!(decode_soroban_u64_small(raw_out), 987);
    println!("Stellar Soroban Val-64 WASM: convert_to_shares=1998, get_amount_out=987 verified!");
}

#[test]
fn verify_cosmwasm_adapter() {
    let wasm_path = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../build/cosmwasm_math.wasm");
    let engine = Engine::default();
    let module = Module::from_file(&engine, &wasm_path).unwrap();
    let mut store = Store::new(&engine, ());
    let instance = Instance::new(&mut store, &module, &[]).unwrap();

    // Verify CosmWasm v8 markers + allocate/deallocate
    instance.get_typed_func::<(), ()>(&mut store, "interface_version_8").unwrap().call(&mut store, ()).unwrap();
    let alloc = instance.get_typed_func::<i32, i32>(&mut store, "allocate").unwrap();
    let region_ptr = alloc.call(&mut store, 64).unwrap();
    assert_eq!(region_ptr, 0x4000);
    instance.get_typed_func::<i32, ()>(&mut store, "deallocate").unwrap().call(&mut store, region_ptr).unwrap();

    let swap = instance.get_typed_func::<(i64, i64, i64, i64), i64>(&mut store, "get_amount_out").unwrap();
    assert_eq!(swap.call(&mut store, (1000, 100_000, 100_000, 30)).unwrap() as u64, 987);
    println!("CosmWasm v8 WASM: allocate/interface_version_8 + get_amount_out=987 verified!");
}

#[test]
fn verify_near_register_borsh_adapter() {
    struct NearHost { input: Vec<u8>, reg0: Vec<u8>, ret: Vec<u8> }
    let wasm_path = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../build/near_math.wasm");
    let engine = Engine::default();
    let module = Module::from_file(&engine, &wasm_path).unwrap();
    let mut linker = Linker::<NearHost>::new(&engine);
    linker.func_wrap("env", "input", |mut c: Caller<'_, NearHost>, _reg: i64| {
        let inp = c.data().input.clone();
        c.data_mut().reg0 = inp;
    }).unwrap();
    linker.func_wrap("env", "read_register", |mut c: Caller<'_, NearHost>, _reg: i64, ptr: i64| {
        let data = c.data().reg0.clone();
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        mem.data_mut(&mut c)[ptr as usize..ptr as usize + data.len()].copy_from_slice(&data);
    }).unwrap();
    linker.func_wrap("env", "value_return", |mut c: Caller<'_, NearHost>, len: i64, ptr: i64| {
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        let bytes = mem.data(&c)[ptr as usize..ptr as usize + len as usize].to_vec();
        c.data_mut().ret = bytes;
    }).unwrap();
    linker.func_wrap("env", "storage_read", |_: Caller<'_, NearHost>, _: i64, _: i64, _: i64| -> i64 { 0 }).unwrap();
    linker.func_wrap("env", "storage_write", |_: Caller<'_, NearHost>, _: i64, _: i64, _: i64, _: i64, _: i64| -> i64 { 0 }).unwrap();
    linker.func_wrap("env", "storage_has_key", |_: Caller<'_, NearHost>, _: i64, _: i64| -> i64 { 0 }).unwrap();
    linker.func_wrap("env", "predecessor_account_id", |_: Caller<'_, NearHost>, _: i64| {}).unwrap();
    linker.func_wrap("env", "register_len", |_: Caller<'_, NearHost>, _: i64| -> i64 { 0 }).unwrap();
    linker.func_wrap("env", "block_timestamp", |_: Caller<'_, NearHost>| -> i64 { 0 }).unwrap();
    linker.func_wrap("env", "keccak256", |_: Caller<'_, NearHost>, _: i64, _: i64, _: i64| {}).unwrap();
    linker.func_wrap("env", "panic_utf8", |_: Caller<'_, NearHost>, _: i64, _: i64| {}).unwrap();

    // Borsh LE-encoded (1000, 100_000, 100_000, 30)
    let mut borsh = Vec::new();
    for v in [1000u64, 100_000, 100_000, 30] {
        borsh.extend_from_slice(&v.to_le_bytes());
    }
    let mut store = Store::new(&engine, NearHost { input: borsh, reg0: vec![], ret: vec![] });
    let inst = linker.instantiate(&mut store, &module).unwrap();
    inst.get_typed_func::<(), ()>(&mut store, "get_amount_out").unwrap().call(&mut store, ()).unwrap();
    let out = u64::from_le_bytes(store.data().ret.clone().try_into().unwrap());
    assert_eq!(out, 987);
    println!("NEAR Protocol register/Borsh WASM: get_amount_out=987 verified!");
}
