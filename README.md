# RV32I 5-stage Pipeline CPU

用 SystemVerilog 寫的 RV32I 子集 CPU。

## Feature

- 5 級 pipeline，含 forwarding、hazard 處理
- 2-bit branch prediction
- I-cache / D-cache
- MMIO

![Cpu 方塊圖](doc/cpu.jpg)

完整的規格、設計說明、除錯紀錄與心得見 [doc/Report.md](doc/Report.md)。

## 支援範圍


| Type | Instructions |
| --- | --- |
| R type | add, sub, and, or, slt |
| I type | addi, lw, slli |
| S type | sw |
| B type | beq |
| J type | jal |

- I-cache：128B、direct-mapped
- D-cache：128B、2-way set associative、write-back、write-allocated
- MMIO：16 個 LED

| 位址 | 用途 |
|---|---|
| `0x000` ~ `0x3ff` | MMIO（LED 在 `0x100` ~ `0x103`） |
| `0x400` ~ `0x7ff` | RAM |
| `0x800` ~ `0xfff` | instruction memory（PC 起始值 `0x800`） |

## 建置與執行

需要：

- Verilator 5s
- RISC-V bare-metal toolchain
- GNU make、C++ compiler ...s

```
$ verilator --version
Verilator 5.054 2026-11-01 rev v5.054
$ riscv32-unknown-elf-gcc --version
riscv32-unknown-elf-gcc (g6afcc4f6d) 16.1.0
Copyright (C) 2026 Free Software Foundation, Inc.
This is free software; see the source for copying conditions.  There is NO
warranty; not even for MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
```

```sh
make help                  # 幫助
make test                   # 單元測試
make app                   # 單元測試通過後，建 CPU simulator 並組譯 app/Cpu.S
make run                   # 執行整合測試
make -C test/private test  # instruction memory 載入與讀取測試
```

## 目錄

```
.
├── rtl/                    # CPU 的 SystemVerilog
├── module/                 # C++ 的 BRAM 模型
├── test/                   # 單元測試（一個 module 一個 .cpp）
│   └── private/            # instruction memory 載入與讀取測試
├── app/                    # 整合測試：組語、linker script、C++ driver
├── doc/                    # 報告與方塊圖
├── riscv_pipelineCpu/      # 移植前的 Vivado 專案（保留參考，不再維護）
├── tb/                     # 移植前的 testbench（已無法使用，保留參考）
└── Makefile
```
