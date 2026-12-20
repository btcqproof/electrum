# BTCQ: ML-DSA-65 (NIST FIPS 204) keys and P2MLDSA signatures.
#
# Uses libbtcq_mldsa65, built from the same PQClean files as BTCQ Core
# (contrib/make_libmldsa65.sh). Key derivation, signature message and context
# string follow doc/btcq/p2mldsa.md in the BTCQ Core repository.

import ctypes
import hashlib
import os
import sys
from typing import Tuple

PUBKEY_SIZE = 1952
SECKEY_SIZE = 4032
SIGNATURE_SIZE = 3309
SEED_SIZE = 32

# FIPS 204 context string of every P2MLDSA signature.
P2MLDSA_CONTEXT = b"BTCQ/P2MLDSA/v0"
# Tag of the 32-byte message that is signed (BIP341 SigMsg, epoch byte included).
SIGHASH_TAG = b"BTCQ/MLDSASighash"
# Tag of the per-key seed: seed_i = TaggedHash(tag, secret || ser32le(i)).
KEY_DERIVE_TAG = b"BTCQ/MLDSAKeyDerive"
# BIP32 path of the two key secrets, below the wallet's root node:
# m/7333'/{0' mainnet, 1' test chains}/0'/{0' receive, 1' change}
BIP32_PURPOSE = 7333


class MLDSAUnavailable(Exception):
    pass


def _lib_names():
    if sys.platform == 'win32':
        return ['libbtcq_mldsa65.dll', 'libbtcq_mldsa65-0.dll']
    if sys.platform == 'darwin':
        return ['libbtcq_mldsa65.dylib']
    return ['libbtcq_mldsa65.so']


def _load_library():
    dirs = [os.path.dirname(os.path.abspath(__file__))]
    meipass = getattr(sys, '_MEIPASS', None)  # pyinstaller bundle
    if meipass:
        dirs += [meipass, os.path.join(meipass, 'electrum')]
    dirs += [os.path.join(sys.prefix, 'lib')]  # AppImage: $APPDIR/usr/lib
    env = os.environ.get('BTCQ_MLDSA65_LIB')
    candidates = [env] if env else []
    for d in dirs:
        candidates += [os.path.join(d, name) for name in _lib_names()]
    candidates += _lib_names()  # system search path
    errors = []
    for path in candidates:
        try:
            lib = ctypes.CDLL(path)
        except OSError as e:
            errors.append(f"{path}: {e}")
            continue
        lib.btcq_mldsa65_keypair_seed.restype = ctypes.c_int
        lib.btcq_mldsa65_keypair_seed.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_char_p]
        lib.btcq_mldsa65_sign.restype = ctypes.c_int
        lib.btcq_mldsa65_sign.argtypes = [ctypes.c_char_p, ctypes.POINTER(ctypes.c_size_t),
                                          ctypes.c_char_p, ctypes.c_size_t,
                                          ctypes.c_char_p, ctypes.c_size_t,
                                          ctypes.c_char_p, ctypes.c_char_p]
        lib.btcq_mldsa65_verify.restype = ctypes.c_int
        lib.btcq_mldsa65_verify.argtypes = [ctypes.c_char_p, ctypes.c_size_t,
                                            ctypes.c_char_p, ctypes.c_size_t,
                                            ctypes.c_char_p, ctypes.c_size_t,
                                            ctypes.c_char_p]
        return lib
    raise MLDSAUnavailable("libbtcq_mldsa65 not found:\n" + "\n".join(errors))


_lib = None


def lib():
    global _lib
    if _lib is None:
        _lib = _load_library()
    return _lib


def keygen(seed: bytes) -> Tuple[bytes, bytes]:
    """FIPS 204 ML-DSA.KeyGen_internal(seed). Returns (public key, secret key)."""
    assert isinstance(seed, (bytes, bytearray)) and len(seed) == SEED_SIZE
    pk = ctypes.create_string_buffer(PUBKEY_SIZE)
    sk = ctypes.create_string_buffer(SECKEY_SIZE)
    if lib().btcq_mldsa65_keypair_seed(pk, sk, bytes(seed)) != 0:
        raise Exception("ML-DSA key generation failed")
    return pk.raw, sk.raw


def sign(seckey: bytes, msg: bytes, *, ctx: bytes = P2MLDSA_CONTEXT, rnd: bytes = None) -> bytes:
    """Hedged ML-DSA.Sign (fresh randomness unless rnd is given)."""
    assert len(seckey) == SECKEY_SIZE
    if rnd is None:
        rnd = os.urandom(32)
    assert len(rnd) == 32
    sig = ctypes.create_string_buffer(SIGNATURE_SIZE)
    siglen = ctypes.c_size_t(0)
    if lib().btcq_mldsa65_sign(sig, ctypes.byref(siglen), msg, len(msg), ctx, len(ctx), seckey, rnd) != 0:
        raise Exception("ML-DSA signing failed")
    assert siglen.value == SIGNATURE_SIZE
    return sig.raw


def verify(sig: bytes, msg: bytes, pubkey: bytes, *, ctx: bytes = P2MLDSA_CONTEXT) -> bool:
    if len(sig) != SIGNATURE_SIZE or len(pubkey) != PUBKEY_SIZE:
        return False
    return lib().btcq_mldsa65_verify(sig, len(sig), msg, len(msg), ctx, len(ctx), pubkey) == 0


def tagged_hash(tag: bytes, msg: bytes) -> bytes:
    t = hashlib.sha256(tag).digest()
    return hashlib.sha256(t + t + msg).digest()


def derive_key_seed(secret: bytes, index: int) -> bytes:
    assert len(secret) == 32 and 0 <= index < 2**32
    return tagged_hash(KEY_DERIVE_TAG, secret + index.to_bytes(4, 'little'))


def program_from_pubkey(pubkey: bytes) -> bytes:
    """The 32-byte witness v2 program: SHA256 of the public key."""
    assert len(pubkey) == PUBKEY_SIZE
    return hashlib.sha256(pubkey).digest()


def sighash_message(preimage: bytes) -> bytes:
    """32-byte message signed for a P2MLDSA input; preimage is the BIP341 key-path
    signature message with its leading epoch byte (as Electrum builds it for taproot)."""
    return tagged_hash(SIGHASH_TAG, preimage)
