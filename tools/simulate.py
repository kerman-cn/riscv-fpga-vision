"""Run the public RTL smoke checks with Icarus Verilog or Vivado XSim."""

import argparse
import os
from pathlib import Path
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[1]
TESTS = {
    "tb_dual_regfile": "DUAL_REGFILE_PASS",
    "tb_dual_prediction": "DUAL_PREDICTION_PASS",
    "tb_dual_fetch_fault": "DUAL_FETCH_FAULT_PASS",
    "tb_muldiv": "MULDIV_UNIT_PASS",
}


def simulate(simulator: str, tool_dir: Path | None, out: Path) -> None:
    def tool(name: str) -> str:
        command = str(tool_dir / name) if tool_dir is not None else name
        resolved = shutil.which(command)
        if resolved is None:
            raise FileNotFoundError(f"Cannot find {command}. Set PATH or --tool-dir.")
        return resolved

    def run(arguments: list[str | Path], directory: Path, log: str) -> str:
        env = os.environ.copy()
        if simulator == "xsim" and os.name == "nt":
            env["PROCESSOR_ARCHITECTURE"] = "AMD64"
        process = subprocess.run(arguments, cwd=directory, capture_output=True, text=True,
                                 errors="replace", env=env, timeout=180)
        output = process.stdout + process.stderr
        (directory / log).write_text(output, encoding="utf-8")
        if process.returncode != 0:
            raise RuntimeError(f"{directory.name}: {log}\n{output[-4000:]}")
        return output

    rtl = ROOT / "rtl"
    sources = sorted(rtl.glob("rv32_*.v"))
    for testbench, marker in TESTS.items():
        directory = out / testbench
        directory.mkdir(parents=True, exist_ok=True)
        if testbench == "tb_muldiv":
            shutil.copyfile(ROOT / "tests/vectors/m_vectors.txt", directory / "m_vectors.txt")
        test = ROOT / "tests" / (testbench + ".sv")
        if simulator == "xsim":
            run([tool("xvlog"), "-sv", "-i", rtl, *sources, test], directory, "compile.log")
            run([tool("xelab"), testbench, "-s", testbench], directory, "elaborate.log")
            output = run([tool("xsim"), testbench, "-runall"], directory, "simulation.log")
        else:
            run([tool("iverilog"), "-g2012", "-I", rtl, "-s", testbench,
                 "-o", "test.vvp", *sources, test], directory, "compile.log")
            output = run([tool("vvp"), "test.vvp"], directory, "simulation.log")
        matches = [line.strip() for line in output.splitlines() if marker in line]
        if not matches or "$fatal" in output.lower() or "fatal:" in output.lower():
            raise RuntimeError(f"{testbench} did not pass; see {directory / 'simulation.log'}")
        print(matches[0], flush=True)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--simulator", choices=["iverilog", "xsim"], default="iverilog")
    parser.add_argument("--tool-dir", type=Path)
    parser.add_argument("--out", type=Path, default=ROOT / "build/sim")
    args = parser.parse_args()
    simulate(args.simulator, args.tool_dir.resolve() if args.tool_dir else None, args.out.resolve())


if __name__ == "__main__":
    main()
