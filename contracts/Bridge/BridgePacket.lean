namespace Contracts.Bridge

/-- Canonical cross-chain bridge packet shared across Arbitrum Stylus, NEAR, and Stellar Soroban. -/
structure BridgePacket where
  srcChain : UInt64
  dstChain : UInt64
  nonce : UInt64
  amount : UInt64
  deriving BEq, DecidableEq, Repr

/-- Encode a `BridgePacket` into 4 canonical 64-bit words (32 bytes). -/
def encodePacket (p : BridgePacket) : List UInt64 :=
  [p.srcChain, p.dstChain, p.nonce, p.amount]

/-- Decode 4 canonical 64-bit words back into a `BridgePacket`. -/
def decodePacket : List UInt64 → Option BridgePacket
  | [src, dst, nonce, amt] => some { srcChain := src, dstChain := dst, nonce := nonce, amount := amt }
  | _ => none

/-- Zero-`sorry` round-trip proof: encoding and decoding never loses or mutates packet fields. -/
theorem decode_encode_packet (p : BridgePacket) :
    decodePacket (encodePacket p) = some p := by
  cases p
  rfl

end Contracts.Bridge
