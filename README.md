# RiverWorkbench · 河流工作台

Windows x64 上的河道与洪泛区分析工具。用 Fortran 和 C 计算非恒定流，用 Rust 桌面工作台查看一维断面、二维网格和水深过程。Python 命令行支持在独立目录计算、查询结果、比较时间序列和导出离线网页。

RiverWorkbench is an independent, experimental hydraulic solver and desktop viewer. It works with a subset of HEC-RAS project and HDF5 formats. It is unaffiliated with USACE or HEC. The repository contains source code only.

## 可以做什么

| 模块 | 公开版范围 |
| --- | --- |
| 几何处理 | 断面水力特性表、已有网格的二维子网格处理 |
| 非恒定流 | 一维河道、部分桥涵、闸坝及蓄水区、二维扩散波和 SWE-ELM、管网计算 |
| 桌面工作台 | 查看水位、流量、水深、地形，读取已有结果中的相应泥沙字段 |
| 命令行 | 工程检查、独立目录运行、查询、对比与离线查看器 |

首版只构建几何预处理和非恒定流水力两个引擎。未包含泥沙求解器、恒定流求解器、水质、热熔岩、DSS 和 SIAM 原生组件。命令行保留部分可选组件接口，可用 `capabilities` 查看本机实际可用的引擎。需要这些组件或额外地形处理的工程可能无法完成计算。

尚不支持溃口发展计算。部分桥涵方案的局部水位偏差超过 1 米。请先查看[数值验证与剩余误差](VALIDATION.md)。研究用途，工程决策前请独立复核输入和结果。

## 从源码构建

在仓库根目录用 PowerShell 操作。需要 64 位 Python 3.12、NumPy、MinGW-w64 GCC 与 gfortran，以及 Rust 的 Windows MSVC 工具链。Python 依赖版本见 [requirements.txt](reconstructed/ras_cli/requirements.txt)。编译器在 PATH 上时可直接运行以下命令。

```powershell
python build.py --test
cargo test --release --locked --manifest-path reconstructed/studio_rs/Cargo.toml -- --include-ignored
cargo build --release --locked --manifest-path reconstructed/studio_rs/Cargo.toml
```

使用其他 MinGW 目录时，给第一条命令加上 `--mingw-bin "C:\mingw64\bin"`。需要检查 Fortran 数组越界时加上 `--bounds`。合成水力测试不需要任何官方算例。

### 配置工程文件读写

原生求解器和查看器使用不同的 HDF5 接口。只用自己有权使用的可信本地运行库。已验证的组合如下，所有文件均为 64 位。

| 相对路径 | 用途 |
| --- | --- |
| `x64/hdf5.dll`、`x64/zlib.dll`、`x64/szip.dll` | 求解器和工程准备脚本，已测 HDF5 1.8.11 |
| `bin64/hdf5.dll` | 结果查询和桌面查看器，已测 HDF5 1.10.6 |

把下方路径换成同时含有 `x64` 与 `bin64` 的本机目录。脚本分进程检查两个版本，只复制表中四个文件到本地运行目录。已有文件内容不同时会停止。它不会下载或安装软件。

```powershell
python configure_runtime.py "C:\path\to\runtime"
python reconstructed/ras_cli/main.py capabilities --json
.\reconstructed\studio_rs\target\release\river-workbench.exe
```

若系统有多个 Python 环境，可以在启动工作台前设置 `$env:RIVER_PYTHON` 为已配置 NumPy 的 Python 可执行文件路径。

### 计算与查看

用自己的非恒定流工程替换下方示例路径。推荐从工程副本开始，给每次计算指定新的输出目录。原生求解器会向工作用 HDF 文件写入结果，请勿将它直接指向原始数据。

```powershell
$cli = "reconstructed/ras_cli/main.py"
python $cli inspect project "C:\models\River\River.prj" --json
python $cli run "C:\models\River\River.prj" --plan p01 --sandbox "runs/trial-01" --json
python $cli results query "runs/trial-01/River.p01.hdf" --variable wse --index 0 --json
```

`--index` 从 0 开始。二维结果还要指定 `--area`。图表中显示的断面和网格编号从 1 开始。读取 HDF 文件时请保留配套工程文件，以便核对单位和位置。

## 源码与许可

- [水力求解器和单元测试](reconstructed/engines/common_unsteady)
- [几何预处理](reconstructed/engines/RasGeomPreprocess/src)
- [桌面工作台](reconstructed/studio_rs)
- [命令行和离线查看器](reconstructed/ras_cli)
- [全断面对照工具](bench/compare_sections.py)

本仓库中的自研代码按 [MIT 许可证](LICENSE) 发布。项目兼容部分 HEC-RAS 7.0.2 文件约定，保留了对应的输入字段、目录和程序接口名称。HEC-RAS 由美国陆军工程兵团水文工程中心开发，相关名称仅用于说明兼容性。项目独立开发，未获官方认证或背书。

仓库不分发原版软件、反编译程序集、官方手册、算例、第三方动态库或编译工具链。外部组件遵循各自条款。可查阅 [HEC 官方资料](https://www.hec.usace.army.mil/software/hec-ras/) 和[使用条款](https://www.hec.usace.army.mil/SOFTWARE/terms_and_conditions.aspx)。
