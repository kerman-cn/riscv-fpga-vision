# PG2L100H / RK3568 integration

The project was prototyped on the RK3568_MES2L100H board with a PG2L100H-6IFBG484. The FACE96 configuration used Pango Design Suite 2022.2-SP6.1, a 25 MHz CPU reference clock, a 131.25 MHz DDR user clock and a two-lane PCIe Endpoint.

`board_top.v` shows the pin-facing integration of the CPU, AI, memory and display path. It depends on a board-specific video SoC adapter and PCIe bridge, Pango clock/DDR/PCIe IP, full board-specific DDR constraints, and a matching firmware ROM. `board_io.fdc` and `pcie_cdc.fdc` capture the I/O and CDC pieces used alongside those dependencies. The design requires a licensed vendor tool installation and matching board resources for complete synthesis and place-and-route. Review the complete clock and pin constraints with the board documentation prior to use.

The original deployment used a 115200 baud UART v2 loader, int8 96 × 96 RGB input, 128-bit DDR and stream beats, and RGB565 output. The host upload utility in `host/` requires NumPy, OpenCV and pyserial, plus a matching payload manifest, model assets and task stream. The RK tool targets the board-specific Linux DMA driver and its expected BAR layout. Obtain the driver separately from its distributor. `display96.py` can render a saved RGB565 frame with Pillow.

The local firmware build uses the published driver and application sources. Build settings are RV32IM+Zicsr, ILP32, 25 MHz, UART 115200, and 32 KiB ROM. The original release firmware SHA-256 was `c73d1678e780cd886846dd0344b9f01a0b5e1d58d9e3396fa96584f119585b96`.
