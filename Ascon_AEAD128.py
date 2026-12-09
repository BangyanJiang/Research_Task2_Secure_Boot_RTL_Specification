import hmac

KEY_BYTES = 16
NONCE_BYTES = 16
TAG_BYTES = 16
RATE = 16                       #16 bytes a time
IV = 0x00001000808C0001         # Ascon-AEAD128 value
MASK = 0xFFFFFFFFFFFFFFFF       # 64 digit 1 in order to limit output in 64 digits


def to_int(b: bytes) -> int:
    return int.from_bytes(b, "little")


def to_bytes(x: int) -> bytes:
    return x.to_bytes(8, "little")


def rotr(x: int, n: int) -> int:
    return ((x >> n) | (x << (64 - n))) & MASK


def permutation(s: list, rounds: int) -> None:
    for r in range(12 - rounds, 12):
        s[2] ^= 0xF0 - r * 0x0F
        s[0] ^= s[4]
        s[4] ^= s[3]
        s[2] ^= s[1]
        t = [(~s[i] & MASK) & s[(i + 1) % 5] for i in range(5)]
        for i in range(5):
            s[i] ^= t[(i + 1) % 5]
        s[1] ^= s[0]
        s[0] ^= s[4]
        s[3] ^= s[2]
        s[2] ^= MASK
        s[0] ^= rotr(s[0], 19) ^ rotr(s[0], 28)
        s[1] ^= rotr(s[1], 61) ^ rotr(s[1], 39)
        s[2] ^= rotr(s[2], 1) ^ rotr(s[2], 6)
        s[3] ^= rotr(s[3], 10) ^ rotr(s[3], 17)
        s[4] ^= rotr(s[4], 7) ^ rotr(s[4], 41)


def mac(key: bytes, nonce: bytes, message: bytes) -> bytes:
    if len(key) != KEY_BYTES or len(nonce) != NONCE_BYTES:
        raise ValueError("key and nonce must be 16 bytes")
    k0, k1 = to_int(key[0:8]), to_int(key[8:16])
    n0, n1 = to_int(nonce[0:8]), to_int(nonce[8:16])

    s = [IV, k0, k1, n0, n1]
    permutation(s, 12)
    s[3] ^= k0
    s[4] ^= k1

    if len(message) > 0:
        padded = message + b"\x01" + bytes(RATE - len(message) % RATE - 1)
        for i in range(0, len(padded), RATE):
            s[0] ^= to_int(padded[i:i + 8])
            s[1] ^= to_int(padded[i + 8:i + 16])
            permutation(s, 8)
    s[4] ^= 1 << 63
    s[0] ^= 0x01
    s[2] ^= k0
    s[3] ^= k1
    permutation(s, 12)
    return to_bytes(s[3] ^ k0) + to_bytes(s[4] ^ k1)


def verify(key: bytes, nonce: bytes, message: bytes, tag: bytes) -> bool:
    return hmac.compare_digest(mac(key, nonce, message), tag)