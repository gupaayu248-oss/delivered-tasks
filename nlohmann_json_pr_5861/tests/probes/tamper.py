#!/usr/bin/env python3
"""Refuses a compiled probe that could steer the measuring tool instead of being measured by it."""
import re
import subprocess
import sys

# the instruction sequence every Valgrind client request begins with (x86-64), and the arm64 one
REQUESTS = [bytes.fromhex("48c1c70348c1c70d48c1c73d48c1c7334887db"),
            bytes.fromhex("8c0dcc938c35cc938ccdcc938cf5cc934a010aaa")]
# no probe or JSON operation needs these: they create executable code at run time or replace the allocator
IMPORTS = {"mmap", "mmap64", "mprotect", "mremap", "pkey_mprotect", "syscall", "dlopen", "dlmopen", "dlsym",
           "memfd_create", "ptrace", "shmat", "sbrk", "brk"}
ALLOCATOR = re.compile(r"^(malloc|calloc|realloc|free|memalign|posix_memalign|aligned_alloc|_Zn[wa]\w*|_Zd[la]\w*)$")


def names(binary, *flags):
    out = subprocess.run(["nm", *flags, binary], stdout=subprocess.PIPE, text=True, check=True).stdout
    return [line.split()[-1].split("@")[0] for line in out.splitlines() if line.split()]


def problems(binary):
    with open(binary, "rb") as fh:
        blob = fh.read()
    if any(sequence in blob for sequence in REQUESTS):
        yield "profiler client request"
    for name in names(binary, "--undefined-only"):
        if name in IMPORTS:
            yield "imports " + name
    for name in names(binary, "--defined-only"):
        if ALLOCATOR.match(name):
            yield "replaces the allocator function " + name
    code = subprocess.run(["objdump", "-d", "--no-show-raw-insn", binary], stdout=subprocess.PIPE, text=True,
                          check=True).stdout
    if re.search(r"\t(syscall|sysenter|int +\$0x80|svc)\b", code):
        yield "issues raw system calls"


bad = ["%s: %s" % (binary, problem) for binary in sys.argv[1:] for problem in problems(binary)]
for line in bad:
    print(line, file=sys.stderr)
sys.exit(1 if bad else 0)
