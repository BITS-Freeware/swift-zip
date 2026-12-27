#!/usr/bin/env python3
"""Fuzz the ZIP reader with mutated archives.

Seeds the fuzzer with the vendored conformance archives, mutates each one,
and writes the mutants to a directory for the Swift fuzz test to read. The
Swift test reads every mutant and checks that the reader never crashes or
hangs; an error is fine, a crash or hang is not.

Usage: scripts/make-fuzz.py COUNT
"""

import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
CONFORMANCE = os.path.join(HERE, "..", "Tests", "ZIPTests", "Conformance")
OUT = os.path.join(CONFORMANCE, "fuzz")


def collect_seeds():
    """Collect the seed archives: every .zip under the conformance tree."""
    seeds = []
    for root, dirs, files in os.walk(CONFORMANCE):
        # Skip the fuzz output directory.
        if "fuzz" in root:
            continue
        for name in files:
            if name.endswith(".zip"):
                seeds.append(os.path.join(root, name))
    return sorted(seeds)


def mutate(data: bytes, rng: random.Random) -> bytes:
    """Apply a few random mutations to the archive."""
    data = bytearray(data)
    if not data:
        return bytes(data)
    n_mutations = rng.randint(1, 8)
    for _ in range(n_mutations):
        if not data:
            break
        kind = rng.randint(0, 3)
        if kind == 0:
            # Flip random bytes.
            for _ in range(rng.randint(1, 16)):
                i = rng.randrange(len(data))
                data[i] = rng.randrange(256)
        elif kind == 1:
            # Truncate.
            cut = rng.randrange(len(data))
            data = data[:cut]
        elif kind == 2:
            # Insert random bytes.
            i = rng.randrange(len(data))
            ins = bytes(rng.randrange(256) for _ in range(rng.randint(1, 32)))
            data = data[:i] + ins + data[i:]
        else:
            # Delete a random span.
            i = rng.randrange(len(data))
            n = rng.randint(1, min(64, len(data) - i))
            data = data[:i] + data[i + n:]
    return bytes(data)


def main():
    count = int(sys.argv[1]) if len(sys.argv) > 1 else 100_000
    seeds = collect_seeds()
    if not seeds:
        print("no seeds found", file=sys.stderr)
        sys.exit(1)

    os.makedirs(OUT, exist_ok=True)
    # Clear old mutants.
    for name in os.listdir(OUT):
        if name.endswith(".zip"):
            os.remove(os.path.join(OUT, name))

    rng = random.Random(20261227)  # fixed seed for reproducibility
    seed_data = [open(s, "rb").read() for s in seeds]
    for i in range(count):
        seed = rng.choice(seed_data)
        mutant = mutate(seed, rng)
        path = os.path.join(OUT, f"mutant-{i:06d}.zip")
        with open(path, "wb") as f:
            f.write(mutant)
    print(f"wrote {count} mutants to {OUT}")


if __name__ == "__main__":
    main()
