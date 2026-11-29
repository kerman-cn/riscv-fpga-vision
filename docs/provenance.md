# Sources and acknowledgments

This public edition documents the project-authored part of a team FPGA competition entry. The processor and accelerator source are from the local TILE2_FIX1 development snapshot. The face application is from the FACE96 UART/PCIe snapshot. The original team integration and later team submission remain separate artifacts. Contributions are credited to the project team, including [yyyyou71](https://github.com/yyyyou71) and [Maximus-IT-dew](https://github.com/Maximus-IT-dew).

| Dependency or reference | Role |
| --- | --- |
| Pango Design Suite and Logos2 DDR3/PCIe IP | FPGA implementation, timing, and physical memory/PCIe interfaces. Obtain the IP and board resources from their distributors under their original terms. |
| [Team repository](https://github.com/yyyyou71/RISCV-) | Source of reference video and PCIe integration work. This public edition contains the project-authored modules and integration interfaces. |
| [EEMBC CoreMark](https://github.com/eembc/coremark) | Processor benchmark. The public edition includes measurement summaries. Obtain the benchmark from upstream. |
| [Ultralytics YOLOv5 v7.0](https://github.com/ultralytics/yolov5/tree/v7.0) and [WIDER FACE](https://shuoyang1213.me/WIDERFACE/) | Model architecture and training data references for the original single-category experiment. Obtain each from its upstream source and review its terms. |

The repository includes generated firmware interface constants such as tensor offsets, anchor metadata and checksums. Trained checkpoints, INT8 parameter blobs, training data, raw device logs, protected board packages and proprietary tooling remain in their respective source archives.
