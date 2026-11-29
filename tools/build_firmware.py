"""Build the FACE96 bare-metal image with a local RISC-V GCC toolchain."""

import argparse
import hashlib
from pathlib import Path
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[1]
FW = ROOT / "firmware"
FLAGS = [
    "-march=rv32im_zicsr", "-mabi=ilp32", "-mcmodel=medlow", "-mno-relax",
    "-msmall-data-limit=0", "-O2", "-ffreestanding", "-fno-builtin",
    "-fno-strict-aliasing", "-fno-pic", "-fno-stack-protector", "-fno-common",
    "-fno-asynchronous-unwind-tables", "-fno-unwind-tables",
    "-ffunction-sections", "-fdata-sections", "-fstack-usage", "-Wall",
    "-Wextra", "-Werror", "-std=gnu11", "-g", "-DSOC_CLOCK_HZ=25000000u",
    "-DSOC_UART_BAUD=115200u",
]


def build(gcc: Path, output: Path) -> None:
    def sibling(name: str) -> Path:
        suffix = ".exe" if gcc.name.endswith(".exe") else ""
        prefix, marker, _ = gcc.name.rpartition("gcc")
        if not marker:
            raise ValueError("Use the real RISC-V GCC executable, ending in gcc or gcc.exe")
        return gcc.with_name(prefix + name + suffix)

    output.mkdir(parents=True, exist_ok=True)
    sources = [
        FW / "crt0.S", FW / "drivers.c", FW / "runtime.c",
        *sorted((FW / "ai").glob("*.c")),
        FW / "apps/face96.c", FW / "apps/face96_load.c",
    ]
    includes = ["-I" + str(FW / name) for name in ("include", "generated")]
    objects = []
    for index, source in enumerate(sources):
        obj = output / f"{index}_{source.stem}.o"
        subprocess.run([gcc, *FLAGS, *includes, "-c", source, "-o", obj], check=True)
        objects.append(obj)

    elf = output / "firmware.elf"
    binary = output / "firmware.bin"
    subprocess.run(
        [gcc, *FLAGS, "-nostdlib", "-nostartfiles", "-Wl,--no-relax,--gc-sections",
         "-Wl,-Map," + str(output / "firmware.map"), "-T", FW / "apps/aiops_link.ld",
         *objects, "-o", elf],
        check=True,
    )
    subprocess.run([sibling("objcopy"), "-O", "binary", elf, binary], check=True)
    image = binary.read_bytes()
    if len(image) > 32 * 1024:
        raise ValueError("Firmware exceeds the 32 KiB ROM")
    rom = image.ljust(32 * 1024, b"\0")
    words = (f"{int.from_bytes(rom[i:i + 4], 'little'):08x}\n" for i in range(0, len(rom), 4))
    (output / "firmware_rom.hex").write_text("".join(words), encoding="ascii")
    print(f"{len(image)} bytes  SHA-256 {hashlib.sha256(image).hexdigest()}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--gcc", default="riscv-none-elf-gcc", help="compiler path or command name")
    parser.add_argument("--out", type=Path, default=ROOT / "build/firmware")
    args = parser.parse_args()
    executable = shutil.which(args.gcc)
    if executable is None:
        parser.error("RISC-V GCC was not found. Set --gcc to its full path.")
    build(Path(executable).absolute(), args.out.resolve())


if __name__ == "__main__":
    main()
