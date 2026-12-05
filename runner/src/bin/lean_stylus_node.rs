use anyhow::{Context, Result};
use brotli::enc::BrotliEncoderParams;
use clap::Parser;
use serde::Serialize;
use std::collections::BTreeMap;
use std::fs;
use std::io::{Read, Write};
use std::net::TcpListener;
use std::path::PathBuf;
use tiny_keccak::{Hasher, Keccak};
use wasmtime::{Caller, Config, Engine, Linker, Module, Store};

#[derive(Parser, Debug)]
#[command(name = "lean-stylus-node", about = "Verified Arbitrum Stylus invariant monitor & Prometheus telemetry node")]
struct Cli {
    /// Directory containing compiled Helium .wasm binaries
    #[arg(long, default_value = "../build")]
    build_dir: PathBuf,

    /// HTTP listen address for /status (JSON) and /metrics (Prometheus)
    #[arg(long, default_value = "127.0.0.1:9108")]
    listen: String,

    /// Run one full verification cycle, print JSON status & Prometheus metrics, and exit
    #[arg(long)]
    once: bool,
}

#[derive(Serialize)]
struct ContractStatus {
    name: String,
    raw_bytes: usize,
    brotli_bytes: usize,
    wasm_keccak256: String,
    wasm_valid: bool,
    invariant_ok: bool,
    sample_fuel: u64,
}

#[derive(Serialize)]
struct NodeStatus {
    node: String,
    version: String,
    contracts_verified: usize,
    all_invariants_ok: bool,
    contracts: Vec<ContractStatus>,
}

struct MockHost {
    calldata: Vec<u8>,
    return_data: Vec<u8>,
    storage: BTreeMap<[u8; 32], [u8; 32]>,
}

fn brotli_len(data: &[u8]) -> Result<usize> {
    let mut out = Vec::new();
    let params = BrotliEncoderParams { quality: 11, ..Default::default() };
    {
        let mut w = brotli::CompressorWriter::with_params(&mut out, 4096, &params);
        w.write_all(data)?;
    }
    Ok(out.len())
}

fn keccak256_hex(data: &[u8]) -> String {
    let mut h = Keccak::v256();
    let mut out = [0u8; 32];
    h.update(data);
    h.finalize(&mut out);
    format!("0x{}", hex::encode(out))
}

fn make_linker(engine: &Engine) -> Result<Linker<MockHost>> {
    let mut linker = Linker::new(engine);
    linker.func_wrap("vm_hooks", "read_args", |mut c: Caller<'_, MockHost>, dest: i32| {
        let data = c.data().calldata.clone();
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        mem.data_mut(&mut c)[dest as usize..dest as usize + data.len()].copy_from_slice(&data);
    })?;
    linker.func_wrap("vm_hooks", "write_result", |mut c: Caller<'_, MockHost>, ptr: i32, len: i32| {
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        let bytes = mem.data(&c)[ptr as usize..ptr as usize + len as usize].to_vec();
        c.data_mut().return_data = bytes;
    })?;
    linker.func_wrap("vm_hooks", "storage_load_bytes32", |mut c: Caller<'_, MockHost>, k: i32, d: i32| {
        let mem = c.get_export("memory").unwrap().into_memory().unwrap();
        let mut key = [0u8; 32];
        key.copy_from_slice(&mem.data(&c)[k as usize..k as usize + 32]);
        let val = c.data().storage.get(&key).copied().unwrap_or([0u8; 32]);
        mem.data_mut(&mut c)[d as usize..d as usize + 32].copy_from_slice(&val);
    })?;
    linker.func_wrap("vm_hooks", "storage_cache_bytes32", |_: Caller<'_, MockHost>, _: i32, _: i32| {})?;
    linker.func_wrap("vm_hooks", "storage_flush_cache", |_: Caller<'_, MockHost>, _: i32| {})?;
    linker.func_wrap("vm_hooks", "msg_sender", |_: Caller<'_, MockHost>, _: i32| {})?;
    linker.func_wrap("vm_hooks", "msg_value", |_: Caller<'_, MockHost>, _: i32| {})?;
    linker.func_wrap("vm_hooks", "block_timestamp", |_: Caller<'_, MockHost>| -> i64 { 1_700_000_000 })?;
    linker.func_wrap("vm_hooks", "native_keccak256", |_: Caller<'_, MockHost>, _: i32, _: i32, _: i32| {})?;
    linker.func_wrap("vm_hooks", "emit_log", |_: Caller<'_, MockHost>, _: i32, _: i32, _: i32| {})?;
    Ok(linker)
}

fn probe_contract(engine: &Engine, linker: &Linker<MockHost>, path: &PathBuf, name: &str, sample_calldata: Option<&[u8]>) -> Result<ContractStatus> {
    let bytes = fs::read(path).with_context(|| format!("read {}", path.display()))?;
    let module = Module::from_binary(engine, &bytes)?;
    let brotli_bytes = brotli_len(&bytes)?;
    let hash = keccak256_hex(&bytes);

    let (invariant_ok, sample_fuel) = if let Some(cd) = sample_calldata {
        let mut store = Store::new(engine, MockHost { calldata: cd.to_vec(), return_data: Vec::new(), storage: BTreeMap::new() });
        store.set_fuel(10_000_000)?;
        let inst = linker.instantiate(&mut store, &module)?;
        let entry = inst.get_typed_func::<i32, i32>(&mut store, "user_entrypoint")?;
        let status = entry.call(&mut store, cd.len() as i32)?;
        let fuel = 10_000_000 - store.get_fuel()?;
        (status == 0, fuel)
    } else {
        (true, 0)
    };

    Ok(ContractStatus {
        name: name.to_string(),
        raw_bytes: bytes.len(),
        brotli_bytes,
        wasm_keccak256: hash,
        wasm_valid: true,
        invariant_ok,
        sample_fuel,
    })
}

fn enc_call(sel: u32, args: &[u64]) -> Vec<u8> {
    let mut out = sel.to_be_bytes().to_vec();
    for &a in args {
        out.extend_from_slice(&[0u8; 24]);
        out.extend_from_slice(&a.to_be_bytes());
    }
    out
}

fn collect_status(build_dir: &PathBuf) -> Result<NodeStatus> {
    let mut cfg = Config::new();
    cfg.consume_fuel(true);
    let engine = Engine::new(&cfg)?;
    let linker = make_linker(&engine)?;

    let targets: Vec<(&str, &str, Option<Vec<u8>>)> = vec![
        ("Counter", "counter.wasm", Some(enc_call(0x6d4ce63c, &[]))),
        ("VaultMath", "vault_math.wasm", Some(enc_call(0x07a2d13a, &[1000, 500, 1000]))),
        ("AmmMath", "amm_math.wasm", Some(enc_call(0x054d50d4, &[1000, 100_000, 100_000, 30]))),
        ("StableswapMath", "stableswap_math.wasm", Some(enc_call(0x7b3e6a11, &[1_000_000, 1_000_000, 100]))),
        ("ClmmMath", "clmm_math.wasm", Some(enc_call(0xae6b2d44, &[1 << 32, 2 << 32, 1_000_000, 0]))),
        ("CircuitBreaker", "circuit_breaker.wasm", Some(enc_call(0x5e6f7081, &[]))),
        ("Poseidon", "poseidon.wasm", Some(enc_call(0x5c3d2a11, &[1, 2]))),
    ];

    let mut contracts = Vec::new();
    for (name, file, cd) in targets {
        let p = build_dir.join(file);
        if p.exists() {
            contracts.push(probe_contract(&engine, &linker, &p, name, cd.as_deref())?);
        }
    }
    let all_ok = contracts.iter().all(|c| c.wasm_valid && c.invariant_ok);
    Ok(NodeStatus {
        node: "lean-stylus-node".to_string(),
        version: "0.1.0".to_string(),
        contracts_verified: contracts.len(),
        all_invariants_ok: all_ok,
        contracts,
    })
}

fn render_prometheus(st: &NodeStatus) -> String {
    let mut out = String::new();
    out.push_str("# HELP helium_contracts_verified Total Helium Stylus contracts verified\n");
    out.push_str("# TYPE helium_contracts_verified gauge\n");
    out.push_str(&format!("helium_contracts_verified {}\n", st.contracts_verified));
    out.push_str("# HELP helium_wasm_brotli_bytes Brotli-compressed WASM size in bytes\n");
    out.push_str("# TYPE helium_wasm_brotli_bytes gauge\n");
    for c in &st.contracts {
        out.push_str(&format!("helium_wasm_brotli_bytes{{contract=\"{}\"}} {}\n", c.name, c.brotli_bytes));
    }
    out.push_str("# HELP helium_contract_sample_fuel Sample execution fuel in wasmtime\n");
    out.push_str("# TYPE helium_contract_sample_fuel gauge\n");
    for c in &st.contracts {
        out.push_str(&format!("helium_contract_sample_fuel{{contract=\"{}\"}} {}\n", c.name, c.sample_fuel));
    }
    out
}

fn main() -> Result<()> {
    let cli = Cli::parse();
    let status = collect_status(&cli.build_dir)?;

    if cli.once {
        println!("=== /status (JSON) ===");
        println!("{}", serde_json::to_string_pretty(&status)?);
        println!("\n=== /metrics (Prometheus) ===");
        print!("{}", render_prometheus(&status));
        if !status.all_invariants_ok {
            std::process::exit(1);
        }
        return Ok(());
    }

    let listener = TcpListener::bind(&cli.listen)?;
    println!("lean-stylus-node listening on http://{} (/status, /metrics)", cli.listen);
    for stream in listener.incoming() {
        if let Ok(mut s) = stream {
            let mut buf = [0u8; 1024];
            let n = s.read(&mut buf).unwrap_or(0);
            let req = String::from_utf8_lossy(&buf[..n]);
            let st = collect_status(&cli.build_dir).unwrap_or_else(|_| NodeStatus {
                node: "lean-stylus-node".into(), version: "0.1.0".into(),
                contracts_verified: 0, all_invariants_ok: false, contracts: vec![],
            });
            let (ctype, body) = if req.starts_with("GET /metrics") {
                ("text/plain; version=0.0.4", render_prometheus(&st))
            } else {
                ("application/json", serde_json::to_string_pretty(&st).unwrap_or_default())
            };
            let resp = format!(
                "HTTP/1.1 200 OK\r\nContent-Type: {}\r\nContent-Length: {}\r\nAccess-Control-Allow-Origin: *\r\n\r\n{}",
                ctype, body.len(), body
            );
            let _ = s.write_all(resp.as_bytes());
        }
    }
    Ok(())
}
