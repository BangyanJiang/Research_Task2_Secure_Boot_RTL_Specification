import random
import sys
from Ascon_AEAD128 import mac, KEY_BYTES, NONCE_BYTES, TAG_BYTES

DEFAULT_SEED = 2026
RANDOM_CASES = 12
MAX_RANDOM_LENGTH = 48
OUTPUT_FILE = "ascon_vectors.txt"

#ascon-c LWC_AEAD_KAT_128_128.txt, PT is empty so CT is the 16 byte tag
KAT_KEY = "000102030405060708090A0B0C0D0E0F"
KAT_NONCE = "101112131415161718191A1B1C1D1E1F"
KNOWN_ANSWERS = [
    (1, "", "4F9C278211BEC9316BF68F46EE8B2EC6"),
    (2, "30", "CCCB674FE18A09A285D6AB11B35675C0"),
    (17, "303132333435363738393A3B3C3D3E3F", "E4230CDB8330EE9DC0CFD7C7B346E6DC"),
    (33, "303132333435363738393A3B3C3D3E3F404142434445464748494A4B4C4D4E4F", "EFC3E78B02AD9A80A6F0548C5B0BB5BA"),
]


def flip_bit(data: bytes, position: int) -> bytes:
    changed = bytearray(data)
    changed[position // 8] ^= 1 << (position % 8)
    return bytes(changed)


def format_case(case_id: int, key: bytes, nonce: bytes, payload: bytes, tag: bytes, expected_pass: int) -> str:
    payload_hex = payload.hex() if len(payload) > 0 else "-"
    return f"{case_id} {key.hex()} {nonce.hex()} {len(payload)} {payload_hex} {tag.hex()} {expected_pass}"


def check_known_answers() -> None:
    for count, ad_hex, tag_hex in KNOWN_ANSWERS:
        tag = mac(bytes.fromhex(KAT_KEY), bytes.fromhex(KAT_NONCE), bytes.fromhex(ad_hex))
        if tag != bytes.fromhex(tag_hex):
            raise SystemExit(f"Python Ascon does not match ascon-c KAT Count = {count}")
    print(f"Python Ascon matches {len(KNOWN_ANSWERS)} ascon-c known answers")


def main() -> None:
    seed = int(sys.argv[1]) if len(sys.argv) > 1 else DEFAULT_SEED
    generator = random.Random(seed)
    print(f"seed = {seed}")
    check_known_answers()

    def random_bytes(count: int) -> bytes:
        return bytes(generator.getrandbits(8) for _ in range(count))

    cases = []

    def add(key: bytes, nonce: bytes, payload: bytes, tag: bytes, expected_pass: int) -> None:
        cases.append(format_case(len(cases), key, nonce, payload, tag, expected_pass))

    #random base vectors, every second one is invalid
    for index in range(RANDOM_CASES):
        key = random_bytes(KEY_BYTES)
        nonce = random_bytes(NONCE_BYTES)
        payload = random_bytes(generator.randint(1, MAX_RANDOM_LENGTH))
        tag = mac(key, nonce, payload)
        if index % 2 == 0:
            add(key, nonce, payload, tag, 1)
            continue
        field = generator.choice(["tag", "payload", "nonce", "key"])
        if field == "tag":
            add(key, nonce, payload, flip_bit(tag, generator.randrange(TAG_BYTES * 8)), 0)
        elif field == "payload":
            add(key, nonce, flip_bit(payload, generator.randrange(len(payload) * 8)), tag, 0)
        elif field == "nonce":
            add(key, flip_bit(nonce, generator.randrange(NONCE_BYTES * 8)), payload, tag, 0)
        else:
            add(flip_bit(key, generator.randrange(KEY_BYTES * 8)), nonce, payload, tag, 0)

    #directed lengths: empty, partial last word, around the 16 byte rate block
    key = random_bytes(KEY_BYTES)
    nonce = random_bytes(NONCE_BYTES)
    payloads = {}
    for length in (0, 5, 6, 7, 15, 16, 17):
        payloads[length] = random_bytes(length)
        add(key, nonce, payloads[length], mac(key, nonce, payloads[length]), 1)

    #directed negatives, original tag kept unless the tag is the field under test
    add(key, nonce, payloads[16], flip_bit(mac(key, nonce, payloads[16]), 0), 0)
    add(key, nonce, flip_bit(payloads[17], 8 * 16), mac(key, nonce, payloads[17]), 0)
    add(key, flip_bit(nonce, 0), payloads[7], mac(key, nonce, payloads[7]), 0)
    add(key, nonce, payloads[0], flip_bit(mac(key, nonce, payloads[0]), 127), 0)

    #ascon-c known answers
    for count, ad_hex, tag_hex in KNOWN_ANSWERS:
        add(bytes.fromhex(KAT_KEY), bytes.fromhex(KAT_NONCE), bytes.fromhex(ad_hex), bytes.fromhex(tag_hex), 1)

    with open(OUTPUT_FILE, "w") as f:
        f.write(f"# Ascon-AEAD128 verify vectors, seed = {seed}\n")
        f.write("# columns: case_id key_hex nonce_hex size_bytes payload_hex provided_tag_hex expected_pass\n")
        f.write("# hex strings are in byte order, leftmost byte first, no 0x prefix\n")
        f.write("# payload_hex is - when size_bytes is 0\n")
        f.write("# expected_pass is 1 for a full 128 bit tag match, else 0\n")
        for line in cases:
            f.write(line + "\n")

    passing = sum(1 for line in cases if line.endswith(" 1"))
    print(f"wrote {len(cases)} cases to {OUTPUT_FILE}: {passing} pass, {len(cases) - passing} fail")


if __name__ == "__main__":
    main()