use anyhow::Result;
use brotli::enc::BrotliEncoderParams;
use std::fs;
use std::io::Write;
use std::path::Path;
use std::time::Instant;
use wasmtime::{Caller, Config, Engine, Linker, Module, Store};

#[derive(Default)]
struct BenchHost {
    args: Vec<u8>,
    result: Vec<u8>,
}

fn brotli_size(bytes: &[u8]) -> usize {
    let mut out = Vec::new();
    let params = BrotliEncoderParams { quality: 11, ..Default::default() };
    {
        let mut w = brotli::CompressorWriter::with_params(&mut out, 4096, &params);
        w.write_all(bytes).unwrap();
    }
    out.len()
}

fn bench_stylus(wasm_path: &str, calldata: &[u8], iters: usize) -> Result<(usize, usize, u64, f64)> {
    let raw = fs::read(wasm_path)?;
    let raw_len = raw.len();
    let br_len = brotli_size(&raw);

    let mut cfg = Config::new();
    cfg.consume_fuel(true);
    let engine = Engine::new(&cfg)?;
    let module = Module::from_file(&engine, Path::new(wasm_path))?;
    let mut linker = Linker::<BenchHost>::new(&engine);
    linker.func_wrap("vm_hooks", "read_args", |mut c: Caller<'_, BenchHost>, dest: i32| {
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        let data = c.data().args.clone();
        mem.write(&mut c, dest as usize, &data).unwrap();
    })?;
    linker.func_wrap("vm_hooks", "write_result", |mut c: Caller<'_, BenchHost>, ptr: i32, len: i32| {
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        let mut buf = vec![0u8; len as usize];
        mem.read(&c, ptr as usize, &mut buf).unwrap();
        c.data_mut().result = buf;
    })?;
    linker.func_wrap("vm_hooks", "storage_load_bytes32", |_: Caller<'_, BenchHost>, _: i32, _: i32| {})?;
    linker.func_wrap("vm_hooks", "storage_cache_bytes32", |_: Caller<'_, BenchHost>, _: i32, _: i32| {})?;
    linker.func_wrap("vm_hooks", "storage_flush_cache", |_: Caller<'_, BenchHost>, _: i32| {})?;
    linker.func_wrap("vm_hooks", "msg_sender", |_: Caller<'_, BenchHost>, _: i32| {})?;
    linker.func_wrap("vm_hooks", "msg_value", |_: Caller<'_, BenchHost>, _: i32| {})?;
    linker.func_wrap("vm_hooks", "block_timestamp", |_: Caller<'_, BenchHost>| -> i64 { 0 })?;
    linker.func_wrap("vm_hooks", "native_keccak256", |_: Caller<'_, BenchHost>, _: i32, _: i32, _: i32| {})?;
    linker.func_wrap("vm_hooks", "emit_log", |_: Caller<'_, BenchHost>, _: i32, _: i32, _: i32| {})?;

    let initial_fuel = 100_000_000u64;
    let mut fuel_used = 0u64;
    let t0 = Instant::now();
    for _ in 0..iters {
        let mut store = Store::new(&engine, BenchHost { args: calldata.to_vec(), result: Vec::new() });
        store.set_fuel(initial_fuel)?;
        let inst = linker.instantiate(&mut store, &module)?;
        let entry = inst.get_typed_func::<i32, i32>(&mut store, "user_entrypoint")?;
        let st = entry.call(&mut store, calldata.len() as i32)?;
        anyhow::ensure!(st == 0, "{wasm_path} returned non-zero status {st}");
        fuel_used = initial_fuel - store.get_fuel()?;
    }
    let avg_us = (t0.elapsed().as_secs_f64() * 1e6) / (iters as f64);
    Ok((raw_len, br_len, fuel_used, avg_us))
}

fn enc_u64_call(sel: u32, args: &[u64]) -> Vec<u8> {
    let mut out = sel.to_be_bytes().to_vec();
    for &a in args {
        let mut w = [0u8; 32];
        w[24..32].copy_from_slice(&a.to_be_bytes());
        out.extend_from_slice(&w);
    }
    out
}

fn main() -> Result<()> {
    let p256_cd = hex::decode(
        "25600004\
         af2bdbe1aa9b6ec1e2ade1d694f41fc71a831d0268e9891562113d8a62add1bf\
         efd48b2aacb6a8fd1140dd9cd45e81d69d2c877b56aaf991c34d0ea84eaf3716\
         f7cb1c942d657c41d436c7a1b6e29f65f3e900dbb9aff4064dc4ab2f843acda8\
         60fed4ba255a9d31c961eb74c6356d68c049b8923b61fa6ce669622e60f29fb6\
         7903fe1008b8bc99a41ae9e95628bc64f2f1b20c2d7e9f5177a3c294d4462299"
    )?;
    let ed_cd = hex::decode(
        "ed255195\
         fc51cd8e6218a1a38da47ed00230f0580816ed13ba3303ac5deb911548908025\
         6291d657deec24024827e69c3abe01a30ce548a284743a445e3680d7db5ac3ac\
         18ff9b538d16f290ae67f760984dc6594a7c15e9716ed28dc027beceea1ec40a\
         af82"
    )?;

    let cases: Vec<(&str, &str, Vec<u8>, usize, &str)> = vec![
        ("P256Passkey (RIP-7212)", "../build/p256_passkey.wasm", p256_cd, 5, "~280,000 gas (Solidity)"),
        ("Ed25519 (RFC 8032)", "../build/ed25519_precompile.wasm", ed_cd, 5, "~500,000+ gas (Solidity)"),
        ("PerpsRiskEngine (isLiquidatable)", "../build/perps_risk_engine.wasm", enc_u64_call(0x90010002, &[2_000, 10, 2_000_000_000, 1_850_000_000, 1, 500]), 50, "~35,000 gas (Solidity)"),
        ("PerpsRiskEngine (matchOrderFill)", "../build/perps_risk_engine.wasm", enc_u64_call(0x90010004, &[50, 30, 2050, 2000, 1]), 50, "~25,000 gas (Solidity)"),
        ("AmmMath (getAmountOut)", "../build/amm_math.wasm", enc_u64_call(0x054d50d4, &[1_000, 100_000, 100_000, 30]), 50, "~26,000 gas (Solidity)"),
        ("VaultMath (convertToShares)", "../build/vault_math.wasm", enc_u64_call(0x07a2d13a, &[1_000, 500, 1_000]), 50, "~24,000 gas (Solidity)"),
        ("StableswapMath (getD)", "../build/stableswap_math.wasm", enc_u64_call(0x7b3e6a11, &[1_000_000, 1_000_000, 100]), 50, "~65,000 gas (Solidity)"),
        ("Poseidon (poseidonHash2)", "../build/poseidon.wasm", enc_u64_call(0x5c3d2a11, &[1, 2]), 20, "~180,000 gas (Solidity)"),
    ];

    println!("| Benchmark | Raw WASM | Brotli (24 KB limit) | Wasmtime Fuel (ops) | Est. Stylus Exec Gas* | Avg Latency | Solidity Baseline |");
    println!("| :--- | :---: | :---: | :---: | :---: | :---: | :---: |");
    for (label, path, cd, iters, sol_ref) in cases {
        let (raw, br, fuel, avg_us) = bench_stylus(path, &cd, iters)?;
        // Stylus canonical conversion: ~10,000 ink = 1 gas; conservative ~2.5 ink / WASM op -> fuel / 4000 gas
        let est_stylus_gas = (fuel / 4000).max(1);
        println!(
            "| **{}** | {} B | **{} B** ({:.1}%) | {} | ~{} gas | {:.0} µs | {} |",
            label, raw, br, (br as f64) / 245.76, fuel, est_stylus_gas, avg_us, sol_ref
        );
    }
    Ok(())
}
