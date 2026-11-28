use anyhow::{anyhow, Context, Result};
use brotli::enc::BrotliEncoderParams;
use clap::Parser;
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::fs;
use std::io::Write;
use std::path::PathBuf;
use tiny_keccak::{Hasher, Keccak};
use wasmtime::{Caller, Config, Engine, Linker, Module, Store};

const STYLUS_MAX_BROTLI_BYTES: usize = 24 * 1024;
const INITIAL_FUEL: u64 = 10_000_000;

#[derive(Parser, Debug)]
#[command(name = "helium-runner", about = "Local Arbitrum Stylus vm_hooks mock runner")]
struct Cli {
    /// Path to compiled .wasm contract
    wasm: PathBuf,

    /// Hex-encoded calldata (with or without 0x prefix)
    #[arg(long, default_value = "")]
    calldata: String,

    /// 20-byte hex sender address (with or without 0x)
    #[arg(long, default_value = "0x0000000000000000000000000000000000000001")]
    sender: String,

    /// 32-byte hex msg.value (big-endian uint256)
    #[arg(long, default_value = "0")]
    value: u64,

    /// Block timestamp (unix seconds)
    #[arg(long, default_value = "1700000000")]
    timestamp: u64,

    /// Optional JSON file to persist contract storage across calls
    #[arg(long)]
    state: Option<PathBuf>,

    /// Only validate WASM and report raw + Brotli sizes (skip execution)
    #[arg(long)]
    check_only: bool,
}

#[derive(Default, Serialize, Deserialize)]
struct PersistedState {
    storage: BTreeMap<String, String>,
}

struct StylusHost {
    calldata: Vec<u8>,
    return_data: Vec<u8>,
    storage: BTreeMap<[u8; 32], [u8; 32]>,
    storage_cache: BTreeMap<[u8; 32], [u8; 32]>,
    sender: [u8; 20],
    msg_value: [u8; 32],
    timestamp: i64,
    logs: Vec<(Vec<[u8; 32]>, Vec<u8>)>,
}

fn parse_hex(s: &str) -> Result<Vec<u8>> {
    let trimmed = s.strip_prefix("0x").unwrap_or(s);
    if trimmed.is_empty() {
        return Ok(Vec::new());
    }
    hex::decode(trimmed).context("invalid hex string")
}

fn parse_address(s: &str) -> Result<[u8; 20]> {
    let bytes = parse_hex(s)?;
    if bytes.len() != 20 {
        return Err(anyhow!("expected 20-byte address, got {} bytes", bytes.len()));
    }
    let mut out = [0u8; 20];
    out.copy_from_slice(&bytes);
    Ok(out)
}

fn brotli_size(data: &[u8]) -> Result<usize> {
    let mut compressed = Vec::new();
    let params = BrotliEncoderParams {
        quality: 11,
        ..Default::default()
    };
    {
        let mut writer = brotli::CompressorWriter::with_params(&mut compressed, 4096, &params);
        writer.write_all(data)?;
    }
    Ok(compressed.len())
}

fn read_mem(caller: &mut Caller<'_, StylusHost>, ptr: i32, len: usize) -> Result<Vec<u8>> {
    let mem = caller
        .get_export("memory")
        .and_then(|e| e.into_memory())
        .ok_or_else(|| anyhow!("missing exported memory"))?;
    let start = ptr as usize;
    let data = mem.data(&*caller);
    let end = start.checked_add(len).ok_or_else(|| anyhow!("memory offset overflow"))?;
    if end > data.len() {
        return Err(anyhow!("out-of-bounds memory read: {}..{}", start, end));
    }
    Ok(data[start..end].to_vec())
}

fn write_mem(caller: &mut Caller<'_, StylusHost>, ptr: i32, bytes: &[u8]) -> Result<()> {
    let mem = caller
        .get_export("memory")
        .and_then(|e| e.into_memory())
        .ok_or_else(|| anyhow!("missing exported memory"))?;
    let start = ptr as usize;
    let data = mem.data_mut(caller);
    let end = start.checked_add(bytes.len()).ok_or_else(|| anyhow!("memory offset overflow"))?;
    if end > data.len() {
        return Err(anyhow!("out-of-bounds memory write: {}..{}", start, end));
    }
    data[start..end].copy_from_slice(bytes);
    Ok(())
}

fn define_vm_hooks(linker: &mut Linker<StylusHost>) -> Result<()> {
    linker.func_wrap("vm_hooks", "read_args", |mut caller: Caller<'_, StylusHost>, dest: i32| -> Result<()> {
        let args = caller.data().calldata.clone();
        write_mem(&mut caller, dest, &args)
    })?;

    linker.func_wrap("vm_hooks", "write_result", |mut caller: Caller<'_, StylusHost>, ptr: i32, len: i32| -> Result<()> {
        let bytes = read_mem(&mut caller, ptr, len as usize)?;
        caller.data_mut().return_data = bytes;
        Ok(())
    })?;

    linker.func_wrap("vm_hooks", "storage_load_bytes32", |mut caller: Caller<'_, StylusHost>, key_ptr: i32, dest_ptr: i32| -> Result<()> {
        let key_bytes = read_mem(&mut caller, key_ptr, 32)?;
        let mut key = [0u8; 32];
        key.copy_from_slice(&key_bytes);
        let val = caller
            .data()
            .storage_cache
            .get(&key)
            .or_else(|| caller.data().storage.get(&key))
            .copied()
            .unwrap_or([0u8; 32]);
        write_mem(&mut caller, dest_ptr, &val)
    })?;

    linker.func_wrap("vm_hooks", "storage_cache_bytes32", |mut caller: Caller<'_, StylusHost>, key_ptr: i32, val_ptr: i32| -> Result<()> {
        let key_bytes = read_mem(&mut caller, key_ptr, 32)?;
        let val_bytes = read_mem(&mut caller, val_ptr, 32)?;
        let mut key = [0u8; 32];
        let mut val = [0u8; 32];
        key.copy_from_slice(&key_bytes);
        val.copy_from_slice(&val_bytes);
        caller.data_mut().storage_cache.insert(key, val);
        Ok(())
    })?;

    linker.func_wrap("vm_hooks", "storage_flush_cache", |mut caller: Caller<'_, StylusHost>, clear: i32| {
        let host = caller.data_mut();
        let entries: Vec<_> = host.storage_cache.iter().map(|(k, v)| (*k, *v)).collect();
        for (k, v) in entries {
            host.storage.insert(k, v);
        }
        if clear != 0 {
            host.storage_cache.clear();
        }
    })?;

    linker.func_wrap("vm_hooks", "msg_sender", |mut caller: Caller<'_, StylusHost>, dest_ptr: i32| -> Result<()> {
        let sender = caller.data().sender;
        write_mem(&mut caller, dest_ptr, &sender)
    })?;

    linker.func_wrap("vm_hooks", "msg_value", |mut caller: Caller<'_, StylusHost>, dest_ptr: i32| -> Result<()> {
        let val = caller.data().msg_value;
        write_mem(&mut caller, dest_ptr, &val)
    })?;

    linker.func_wrap("vm_hooks", "block_timestamp", |caller: Caller<'_, StylusHost>| -> i64 {
        caller.data().timestamp
    })?;

    linker.func_wrap("vm_hooks", "native_keccak256", |mut caller: Caller<'_, StylusHost>, bytes_ptr: i32, len: i32, out_ptr: i32| -> Result<()> {
        let input = read_mem(&mut caller, bytes_ptr, len as usize)?;
        let mut hasher = Keccak::v256();
        let mut out = [0u8; 32];
        hasher.update(&input);
        hasher.finalize(&mut out);
        write_mem(&mut caller, out_ptr, &out)
    })?;

    linker.func_wrap("vm_hooks", "emit_log", |mut caller: Caller<'_, StylusHost>, data_ptr: i32, len: i32, topics_count: i32| -> Result<()> {
        let total = read_mem(&mut caller, data_ptr, len as usize)?;
        let n_topics = topics_count as usize;
        let topics_bytes = n_topics * 32;
        if total.len() < topics_bytes {
            return Err(anyhow!("emit_log buffer smaller than {} topics", n_topics));
        }
        let mut topics = Vec::with_capacity(n_topics);
        for i in 0..n_topics {
            let mut t = [0u8; 32];
            t.copy_from_slice(&total[i * 32..(i + 1) * 32]);
            topics.push(t);
        }
        let payload = total[topics_bytes..].to_vec();
        caller.data_mut().logs.push((topics, payload));
        Ok(())
    })?;

    linker.func_wrap("vm_hooks", "pay_for_memory_grow", |_caller: Caller<'_, StylusHost>, _pages: i32| {});

    Ok(())
}

fn main() -> Result<()> {
    let cli = Cli::parse();
    let wasm_bytes = fs::read(&cli.wasm).with_context(|| format!("failed to read {}", cli.wasm.display()))?;
    let raw_size = wasm_bytes.len();
    let comp_size = brotli_size(&wasm_bytes)?;

    let mut config = Config::new();
    config.consume_fuel(true);
    let engine = Engine::new(&config)?;
    let module = Module::from_binary(&engine, &wasm_bytes).context("WASM validation failed")?;

    println!(
        "WASM valid: raw={} bytes, brotli={} bytes (limit={} bytes, {:.1}% used)",
        raw_size,
        comp_size,
        STYLUS_MAX_BROTLI_BYTES,
        (comp_size as f64 / STYLUS_MAX_BROTLI_BYTES as f64) * 100.0
    );

    if comp_size > STYLUS_MAX_BROTLI_BYTES {
        return Err(anyhow!("Brotli size {} exceeds Stylus 24KB limit", comp_size));
    }

    if cli.check_only {
        return Ok(());
    }

    let mut storage = BTreeMap::new();
    if let Some(state_path) = &cli.state {
        if state_path.exists() {
            let text = fs::read_to_string(state_path)?;
            let persisted: PersistedState = serde_json::from_str(&text)?;
            for (k_hex, v_hex) in persisted.storage {
                let k = parse_hex(&k_hex)?;
                let v = parse_hex(&v_hex)?;
                if k.len() == 32 && v.len() == 32 {
                    let mut kb = [0u8; 32];
                    let mut vb = [0u8; 32];
                    kb.copy_from_slice(&k);
                    vb.copy_from_slice(&v);
                    storage.insert(kb, vb);
                }
            }
        }
    }

    let mut msg_value = [0u8; 32];
    msg_value[24..32].copy_from_slice(&cli.value.to_be_bytes());

    let host = StylusHost {
        calldata: parse_hex(&cli.calldata)?,
        return_data: Vec::new(),
        storage,
        storage_cache: BTreeMap::new(),
        sender: parse_address(&cli.sender)?,
        msg_value,
        timestamp: cli.timestamp as i64,
        logs: Vec::new(),
    };

    let mut store = Store::new(&engine, host);
    store.set_fuel(INITIAL_FUEL)?;

    let mut linker = Linker::new(&engine);
    define_vm_hooks(&mut linker)?;

    let instance = linker.instantiate(&mut store, &module)?;
    let entrypoint = instance
        .get_typed_func::<i32, i32>(&mut store, "user_entrypoint")
        .context("missing user_entrypoint(i32) -> i32 export")?;

    let args_len = store.data().calldata.len() as i32;
    let status = entrypoint.call(&mut store, args_len)?;
    let fuel_used = INITIAL_FUEL - store.get_fuel()?;

    // On success (status == 0), flush cache & persist state if requested
    if status == 0 {
        let host = store.data_mut();
        let entries: Vec<_> = host.storage_cache.iter().map(|(k, v)| (*k, *v)).collect();
        for (k, v) in entries {
            host.storage.insert(k, v);
        }
        host.storage_cache.clear();

        if let Some(state_path) = &cli.state {
            let mut persisted = PersistedState::default();
            for (k, v) in &host.storage {
                persisted.storage.insert(hex::encode(k), hex::encode(v));
            }
            fs::write(state_path, serde_json::to_string_pretty(&persisted)?)?;
        }
    }

    println!("status={} fuel_used={} return_data=0x{}", status, fuel_used, hex::encode(&store.data().return_data));
    if status != 0 {
        std::process::exit(status);
    }
    Ok(())
}
