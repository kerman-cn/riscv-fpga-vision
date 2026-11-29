# RISC-V FPGA Vision

An undergraduate FPGA research and engineering project developed for a RISC-V processor and applications competition. The design combines a custom RV32IM + Zicsr core, an integer inference accelerator, and a 96 × 96 face detection demonstration on the Pango PG2L100H FPGA with an RK3568 host.

## Design

| Component | Implementation |
| --- | --- |
| Processor | Five-stage pipeline with configurable in-order dual issue, architectural retirement, machine-mode CSRs, and hardware multiply/divide |
| Front end and memory | Branch prediction, return-address stack, two-way instruction/data caches, burst arbitration, and on-chip memory |
| Inference | CPU-scheduled integer accelerator with tiled operations, DMA windows, and 64-bit accumulation |
| Demo | UART image loading with CRC and readback, inference and box overlay on the FPGA, and an RGB565 frame interface for the RK host |

The host sends the input and model assets over UART. The RISC-V firmware dispatches inference work, decodes the detection boxes, and commits a frame. The board design routes the frame toward an RK3568 display host through PCIe. The measurements below distinguish FPGA execution from downstream display validation.

## Measurements

| Physical board configuration | Clock | CoreMark | CoreMark/MHz |
| --- | ---: | ---: | ---: |
| EVOLVE5 balanced, immediate branch recovery | 25 MHz | 93.49 | 3.74 |
| FRONT2/CLK40, registered branch recovery | 40 MHz | 145.61 | 3.64 |

Each row summarizes three physical-board runs of 2,048 iterations per mode, with matching cycles and passing CRC and duration checks. The two configurations differ in microarchitecture. [CoreMark measurement record](docs/measurements/coremark.json)

The FACE96 FPGA run processed one 96 × 96 input after 8,019 acknowledged upload blocks. It completed 1,078 accelerator jobs and returned one face box. The total recorded execution time was 24.26 seconds at 25 MHz, excluding the UART upload. The RK PCIe DMA and HDMI display steps were pending for this run. [FACE96 FPGA measurement record](docs/measurements/face96.json)

## Run the source checks

With Python 3.12 and Vivado XSim:

```sh
python tools/simulate.py --simulator xsim --tool-dir /path/to/Vivado/bin
```

XSim 2025.2 passed the dual-issue register file checks (6,000 vectors), branch prediction (6 cases), fetch fault order (48 cases) and M-extension arithmetic (17,952 vectors plus 48 cancellation cases). Generated files and logs go under `build/`. The script also accepts `--simulator iverilog` for an Icarus Verilog installation.

With RISC-V bare-metal GCC 15.2:

```sh
python tools/build_firmware.py --gcc /path/to/riscv-none-elf-gcc
```

This builds the 25 MHz FACE96 firmware and writes an ELF, binary, and ROM hex file. The verified build was 16,396 bytes and matched the original firmware SHA-256 recorded in the integration notes. On Windows, pass the full path ending in `riscv-none-elf-gcc.exe`.

The [board integration notes](integration/pg2l100h/README.md) document the separate Pango DDR/PCIe integration and RK driver dependencies. The public source snapshot supports CPU simulation and firmware builds. A full hardware build also requires the board integration dependencies and the matching model payload.

## 中文简介

本科阶段团队科研工程项目，主题为自研 RISC-V 处理器与 FPGA 端视觉推理。公开版收录自研 CPU、SoC、整数加速器、部署固件、主机工具及代表性验证。25/40 MHz 数据来自不同实板 CPU 配置。FACE96 的实板记录覆盖 FPGA 推理，RK 侧收帧和 HDMI 显示待验证。

## License and acknowledgments

The project-authored source in this public snapshot is released under the [MIT License](LICENSE). See the [third-party and team acknowledgments](docs/provenance.md) for the board, benchmark, vision model and original team integration.
