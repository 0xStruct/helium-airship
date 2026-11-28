namespace Helium.Emit

/-- Encode an unsigned 32-bit integer as unsigned LEB128. -/
def encodeU32 (n : UInt32) : ByteArray := Id.run do
  let mut v := n
  let mut out := ByteArray.empty
  repeat do
    let byte : UInt8 := (v &&& 0x7F).toUInt8
    v := v >>> 7
    if v == 0 then
      out := out.push byte
      break
    else
      out := out.push (byte ||| 0x80)
  return out

/-- Encode a natural number as unsigned LEB128. -/
def encodeNat (n : Nat) : ByteArray :=
  encodeU32 n.toUInt32

/-- Encode a signed 64-bit integer as signed LEB128 using bit-level two's complement. -/
def encodeI64Bits (bits : UInt64) : ByteArray := Id.run do
  let mut v := bits
  let mut out := ByteArray.empty
  let isNeg := (bits &&& ((1 : UInt64) <<< 63)) != 0
  repeat do
    let byte : UInt8 := (v &&& 0x7F).toUInt8
    v := v >>> 7
    if isNeg then
      v := v ||| ((0x7F : UInt64) <<< 57)
    let signBit := (byte &&& 0x40) != 0
    if (v == 0 && !signBit) || (v == 0xFFFFFFFFFFFFFFFF && signBit) then
      out := out.push byte
      break
    else
      out := out.push (byte ||| 0x80)
  return out

/-- Encode a signed 32-bit integer via 32-bit two's complement bits. -/
def encodeI32Bits (bits : UInt32) : ByteArray := Id.run do
  let mut v := bits
  let mut out := ByteArray.empty
  let isNeg := (bits &&& ((1 : UInt32) <<< 31)) != 0
  repeat do
    let byte : UInt8 := (v &&& 0x7F).toUInt8
    v := v >>> 7
    if isNeg then
      v := v ||| ((0x7F : UInt32) <<< 25)
    let signBit := (byte &&& 0x40) != 0
    if (v == 0 && !signBit) || (v == 0xFFFFFFFF && signBit) then
      out := out.push byte
      break
    else
      out := out.push (byte ||| 0x80)
  return out

/-- Encode an ASCII/UTF-8 string as a WASM name (length-prefixed byte vector). -/
def encodeName (s : String) : ByteArray :=
  let bytes := s.toUTF8
  encodeNat bytes.size ++ bytes

end Helium.Emit
