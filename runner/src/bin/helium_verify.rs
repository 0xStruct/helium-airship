use anyhow::{anyhow, Context, Result};
use brotli::enc::BrotliEncoderParams;
use clap::Parser;
use serde::Serialize;
use std::fs;
use std::io::{Read, Write};
use std::path::PathBuf;
use tiny_keccak::{Hasher, Keccak};
use wasmtime::{Engine, Module};

const STYLUS_PREFIX: [u8; 4] = [0xEF, 0xF0, 0x00, 0x00];
const STYLUS_MAX_BROTLI: usize = 24 * 1024;

#[derive(Parser, Debug)]
#[command(name = "helium-verify", about = "Reproducible Stylus WASM & 0xEFF00000 Brotli bytecode attestation verifier")]
struct Cli {
    /// Path to locally compiled Helium .wasm binary
    #[arg(long)]
    wasm: PathBuf,

    /// Optional hex-encoded on-chain Stylus bytecode (0xEFF00000 || brotli(wasm)) to match against
    #[arg(long)]
    onchain_hex: Option<String>,

    /// Optional contract name for attestation metadata
    #[arg(long, default_value = "HeliumContract")]
    name: String,

    /// Emit Stylus on-chain deployment payload (0xEFF00000 || brotli(wasm)) as hex
    #[arg(long)]
    emit_stylus_hex: bool,
}

#[derive(Serialize)]
struct Attestation {
    contract: String,
    wasm_valid: bool,
    raw_bytes: usize,
    brotli_bytes: usize,
    stylus_payload_bytes: usize,
    within_24kb_limit: bool,
    wasm_keccak256: String,
    stylus_payload_keccak256: String,
    onchain_match: Option<bool>,
}

fn keccak256_hex(data: &[u8]) -> String {
    let mut h = Keccak::v256();
    let mut out = [0u8; 32];
    h.update(data);
    h.finalize(&mut out);
    format!("0x{}", hex::encode(out))
}

fn brotli_compress(data: &[u8]) -> Result<Vec<u8>> {
    let mut out = Vec::new();
    let params = BrotliEncoderParams {
        quality: 11,
        ..Default::default()
    };
    {
        let mut w = brotli::CompressorWriter::with_params(&mut out, 4096, &params);
        w.write_all(data)?;
    }
    Ok(out)
}

fn brotli_decompress(data: &[u8]) -> Result<Vec<u8>> {
    let mut out = Vec::new();
    let mut r = brotli::Decompressor::new(data, 4096);
    r.read_to_end(&mut out)?;
    Ok(out)
}

fn main() -> Result<()> {
    let cli = Cli::parse();
    let wasm = fs::read(&cli.wasm).with_context(|| format!("failed to read {}", cli.wasm.display()))?;

    // 1. Validate WASM module
    let engine = Engine::default();
    let _module = Module::from_binary(&engine, &wasm).context("WASM validation failed")?;

    // 2. Construct Stylus on-chain payload: 0xEFF00000 || brotli(wasm)
    let compressed = brotli_compress(&wasm)?;
    let mut stylus_payload = Vec::with_capacity(4 + compressed.len());
    stylus_payload.extend_from_slice(&STYLUS_PREFIX);
    stylus_payload.extend_from_slice(&compressed);

    if cli.emit_stylus_hex {
        println!("0x{}", hex::encode(&stylus_payload));
        return Ok(());
    }

    // 3. Optional on-chain bytecode verification (strips 0xEFF00000, decompresses, compares exact WASM)
    let onchain_match = if let Some(hex_str) = &cli.onchain_hex {
        let trimmed = hex_str.strip_prefix("0x").unwrap_or(hex_str);
        let raw_onchain = hex::decode(trimmed).context("invalid --onchain-hex")?;
        if raw_onchain.len() < 4 || raw_onchain[0..4] != STYLUS_PREFIX {
            return Err(anyhow!("on-chain bytecode missing 0xEFF00000 Stylus prefix"));
        }
        let decompressed = brotli_decompress(&raw_onchain[4..])
            .context("failed to decompress Stylus Brotli payload")?;
        let matched = decompressed == wasm;
        if !matched {
            return Err(anyhow!(
                "bytecode mismatch: local wasm keccak={} vs on-chain decompressed keccak={}",
                keccak256_hex(&wasm),
                keccak256_hex(&decompressed)
            ));
        }
        Some(true)
    } else {
        None
    };

    let att = Attestation {
        contract: cli.name,
        wasm_valid: true,
        raw_bytes: wasm.len(),
        brotli_bytes: compressed.len(),
        stylus_payload_bytes: stylus_payload.len(),
        within_24kb_limit: compressed.len() <= STYLUS_MAX_BROTLI,
        wasm_keccak256: keccak256_hex(&wasm),
        stylus_payload_keccak256: keccak256_hex(&stylus_payload),
        onchain_match,
    };

    println!("{}", serde_json::to_string_pretty(&att)?);
    if !att.within_24kb_limit {
        return Err(anyhow!("Brotli size exceeds Stylus 24KB limit"));
    }
    Ok(())
}
