# BTCQ proof-of-work rules for header verification, ported from BTCQ Core (src/pow.cpp).
#
# - next_bits():     the ASERT target every BTCQ block must carry (GetNextASERTWorkRequired)
# - check_auxpow():  the merged-mining proof of a merge-mined block (CheckAuxPow + parent PoW)
# - header_work():   the work a header adds to its chain (GetBlockProof)
#
# All arithmetic follows the C++ code exactly, including its integer division and 64-bit wraparound,
# so a header is accepted here if and only if BTCQ Core accepts its bits and proof of work.

from typing import NamedTuple, Optional, Tuple

from .crypto import sha256d


class AsertParams(NamedTuple):
    pow_limit: int
    spacing: int
    half_life: int
    anchor_bits: int        # 0: use the genesis block's bits
    late_step: int          # 0: no late-block easing
    allow_min_difficulty: bool


ASERT_PARAMS = {
    'mainnet': AsertParams(
        pow_limit=0x00000000ffffffffffffffffffffffffffffffffffffffffffffffffffffffff,
        spacing=600, half_life=6 * 60 * 60, anchor_bits=0x1a0c0269, late_step=60 * 60,
        allow_min_difficulty=False),
    'testnet': AsertParams(
        pow_limit=0x00000377ae000000000000000000000000000000000000000000000000000000,
        spacing=600, half_life=24 * 60 * 60, anchor_bits=0, late_step=0,
        allow_min_difficulty=True),
}

AUXPOW_CHAIN_ID = 0x7333
MAX_AUXPOW_SIZE = 7500
MERGED_MINING_HEADER = bytes.fromhex('fabe6d6d')
VERSION_AUXPOW = 0x100

_U64 = (1 << 64) - 1
_U256 = (1 << 256) - 1


class PowError(Exception):
    pass


def set_compact(bits: int) -> int:
    """arith_uint256::SetCompact (negative and overflowing values are refused)."""
    size = bits >> 24
    word = bits & 0x007fffff
    if size <= 3:
        target = word >> (8 * (3 - size))
    else:
        target = word << (8 * (size - 3))
    if word != 0 and (bits & 0x00800000):
        raise PowError('negative target')
    if word != 0 and (size > 34 or (word > 0xff and size > 33) or (word > 0xffff and size > 32)):
        raise PowError('target overflow')
    return target & _U256


def get_compact(target: int) -> int:
    """arith_uint256::GetCompact."""
    size = (target.bit_length() + 7) // 8
    if size <= 3:
        compact = (target << (8 * (3 - size))) & _U64
    else:
        compact = (target >> (8 * (size - 3))) & _U64
    if compact & 0x00800000:
        compact >>= 8
        size += 1
    return (compact | (size << 24)) & 0xffffffff


def _cdiv(a: int, b: int) -> int:
    """C++ integer division: truncates toward zero."""
    q = abs(a) // abs(b)
    return q if (a >= 0) == (b >= 0) else -q


def calculate_asert(ref_target: int, spacing: int, time_diff: int, height_diff: int,
                    pow_limit: int, half_life: int) -> int:
    if not (0 < ref_target <= pow_limit) or height_diff < 0:
        raise PowError('bad ASERT input')
    numerator = time_diff - spacing * (height_diff + 1)
    limit = (1 << (63 - 16)) - 1
    numerator = max(-limit, min(limit, numerator))
    exponent = _cdiv(numerator * 65536, half_life)
    shifts = exponent >> 16                 # arithmetic shift, as in C++20
    frac = exponent & 0xffff
    poly = (195766423245049 * frac + 971821376 * frac * frac + 5127 * frac * frac * frac + (1 << 47)) & _U64
    factor = 65536 + ((poly >> 48) & 0xffffffff)
    next_target = ref_target * factor
    shifts -= 16
    if shifts <= 0:
        next_target >>= -shifts
    else:
        shifted = (next_target << shifts) & _U256
        next_target = pow_limit if (shifted >> shifts) != next_target else shifted
    if next_target == 0:
        next_target = 1
    elif next_target > pow_limit:
        next_target = pow_limit
    return next_target


def next_bits(params: AsertParams, genesis: dict, prev: dict, header: dict) -> int:
    """nBits the block after `prev` must have (GetNextASERTWorkRequired). Headers are dicts with
    'timestamp', 'bits' and 'block_height'; `genesis` is the anchor (height 0)."""
    if params.allow_min_difficulty and header['timestamp'] > prev['timestamp'] + params.spacing * 2:
        return get_compact(params.pow_limit)
    ref_target = set_compact(params.anchor_bits or genesis['bits'])
    time_diff = prev['timestamp'] - (genesis['timestamp'] - params.spacing)
    if params.late_step > 0:
        late = header['timestamp'] - prev['timestamp']
        if late >= params.late_step:
            time_diff += _cdiv(late, params.late_step) * params.late_step
    height_diff = prev['block_height'] - genesis['block_height']
    return get_compact(calculate_asert(ref_target, params.spacing, time_diff, height_diff,
                                       params.pow_limit, params.half_life))


def header_work(bits: int) -> int:
    """GetBlockProof: expected number of hashes for a target."""
    target = set_compact(bits)
    if target == 0:
        return 0
    return ((_U256 - target) // (target + 1)) + 1


# --- AuxPoW -------------------------------------------------------------------------------------

class _Reader:
    def __init__(self, data: bytes):
        self.data, self.pos = data, 0

    def read(self, n: int) -> bytes:
        if n < 0 or self.pos + n > len(self.data):
            raise PowError('auxpow: truncated')
        b = self.data[self.pos:self.pos + n]
        self.pos += n
        return b

    def u32(self) -> int:
        return int.from_bytes(self.read(4), 'little')

    def i32(self) -> int:
        return int.from_bytes(self.read(4), 'little', signed=True)

    def varint(self) -> int:
        n = self.read(1)[0]
        if n < 0xfd:
            return n
        size = {0xfd: 2, 0xfe: 4, 0xff: 8}[n]
        v = int.from_bytes(self.read(size), 'little')
        if v < {2: 0xfd, 4: 0x10000, 8: 0x100000000}[size]:
            raise PowError('auxpow: non-canonical size')
        return v

    def varbytes(self) -> bytes:
        return self.read(self.varint())


def _read_coinbase(r: _Reader) -> Tuple[bytes, bytes]:
    """Read a transaction serialized without witness; return (txid bytes, scriptSig of input 0)."""
    start = r.pos
    r.read(4)                                   # version
    n_in = r.varint()
    if n_in == 0:
        raise PowError('auxpow-no-coinbase')    # also the witness marker, which is not allowed here
    script_sig = b''
    for i in range(n_in):
        r.read(36)
        s = r.varbytes()
        if i == 0:
            script_sig = s
        r.read(4)
    for _ in range(r.varint()):
        r.read(8)
        r.varbytes()
    r.read(4)                                   # locktime
    return sha256d(r.data[start:r.pos]), script_sig


def _merkle_branch(h: bytes, branch, index: int) -> bytes:
    if index == -1:
        return bytes(32)
    for other in branch:
        h = sha256d(other + h) if (index & 1) else sha256d(h + other)
        index >>= 1
    return h


def _expected_index(nonce: int, chain_id: int, height: int) -> int:
    rand = nonce
    rand = (rand * 1103515245 + 12345) & 0xffffffff
    rand = (rand + chain_id) & 0xffffffff
    rand = (rand * 1103515245 + 12345) & 0xffffffff
    return rand % (1 << height)


def check_auxpow(raw_header: bytes, auxpow: bytes, chain_id: int = AUXPOW_CHAIN_ID) -> None:
    """Check the AuxPoW of a merge-mined 80-byte header, as CheckBlockProofOfWork does: the parent
    block commits to this header and its hash meets this header's target. Raises PowError."""
    if len(raw_header) != 80:
        raise PowError('bad header size')
    version = int.from_bytes(raw_header[0:4], 'little')
    if not version & VERSION_AUXPOW:
        raise PowError('auxpow-without-flag')
    if len(auxpow) > MAX_AUXPOW_SIZE:
        raise PowError('auxpow-too-large')
    r = _Reader(auxpow)
    coinbase_txid, script = _read_coinbase(r)
    r.read(32)                                  # hashBlock, unused
    branch = [r.read(32) for _ in range(r.varint())]
    index = r.i32()
    chain_branch = [r.read(32) for _ in range(r.varint())]
    chain_index = r.i32()
    parent = r.read(80)
    if r.pos != len(auxpow):
        raise PowError('auxpow: trailing data')
    if index != 0:
        raise PowError('auxpow-not-coinbase')
    if len(chain_branch) > 30:
        raise PowError('auxpow-chain-branch-too-long')
    if len(branch) > 30:
        raise PowError('auxpow-branch-too-long')
    if _merkle_branch(coinbase_txid, branch, index) != parent[36:68]:
        raise PowError('auxpow-bad-merkle-root')
    root = _merkle_branch(sha256d(raw_header), chain_branch, chain_index)[::-1]
    pc = script.find(root)
    if pc < 0:
        raise PowError('auxpow-missing-root')
    pc_head = script.find(MERGED_MINING_HEADER)
    if pc_head < 0:
        raise PowError('auxpow-missing-header')
    if script.find(MERGED_MINING_HEADER, pc_head + 1) >= 0:
        raise PowError('auxpow-multiple-headers')
    if pc_head + len(MERGED_MINING_HEADER) != pc:
        raise PowError('auxpow-header-not-before-root')
    pc += len(root)
    if len(script) - pc < 8:
        raise PowError('auxpow-missing-size-nonce')
    size = int.from_bytes(script[pc:pc + 4], 'little')
    if size != (1 << len(chain_branch)):
        raise PowError('auxpow-bad-tree-size')
    nonce = int.from_bytes(script[pc + 4:pc + 8], 'little')
    if chain_index != _expected_index(nonce, chain_id, len(chain_branch)):
        raise PowError('auxpow-wrong-chain-index')
    bits = int.from_bytes(raw_header[72:76], 'little')
    target = set_compact(bits)
    if int.from_bytes(sha256d(parent), 'little') > target:
        raise PowError('high-hash')


def check_header_pow(raw_header: bytes, auxpow: Optional[bytes]) -> None:
    """Proof of work of an 80-byte header: its own hash, or its AuxPoW if merge-mined."""
    version = int.from_bytes(raw_header[0:4], 'little')
    if version & VERSION_AUXPOW:
        if not auxpow:
            raise PowError('auxpow-missing')
        check_auxpow(raw_header, auxpow)
        return
    target = set_compact(int.from_bytes(raw_header[72:76], 'little'))
    if int.from_bytes(sha256d(raw_header), 'little') > target:
        raise PowError('high-hash')
