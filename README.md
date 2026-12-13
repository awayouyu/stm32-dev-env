# STM32 + VS Code 开发环境

![firmware-build](https://github.com/Zero2023/stm32-dev-env/actions/workflows/build.yml/badge.svg)
![license](https://img.shields.io/github/license/Zero2023/stm32-dev-env)

一套**与具体工程解耦**的 STM32 开发环境：CMake + Ninja 构建、GNU Arm GCC 交叉编译、OpenOCD 烧录与调试，VS Code 负责编辑、IntelliSense 和断点调试。把任意 STM32CubeMX 工程放进子目录即可编译，不需要每换一个工程就重配一遍 include、链接脚本和调试配置。

仓库里附了一个 F103 示例工程（`examples/RGB_BREATH`），用来证明这套构建链是能跑通的，也让 CI 有东西可编。

---

## 为什么做这个

CubeMX 能生成 CubeIDE、Keil、CMake 三套工程，但每套都要单独配环境；工程一多就会出现：

- 每个工程各自一份 `Debug/` 目录，烧录脚本不知道怎么选；
- 换电脑或重装后，include 路径、链接脚本、调试器路径全部要重配；
- 想看外设寄存器，还得手动挂 SVD；
- 没有人帮你验证"这个工程现在还能不能编过"。

这个工作区把这些事收敛成三个入口：**一个构建预设、一个工程选择器、一个调试配置**。

```mermaid
flowchart LR
  A[CubeMX 工程<br/>.ioc + Core/ + Drivers/] --> B[统一 CMake 构建]
  B --> C[build/Debug/firmware.elf]
  C --> D[OpenOCD 烧录<br/>ST-Link / CMSIS-DAP]
  C --> E[GDB 调试 + SVD 寄存器视图]
  C --> F[CI：arm-none-eabi-gcc 编译验证]
```

## 特性

| 能力 | 说明 |
| --- | --- |
| 多工程共存 | 任意深度放入 CubeMX 工程，自动发现；`STM32_ACTIVE_TARGET` 记录当前调试目标 |
| 两种工程形态 | 统一构建（6 行 `CMakeLists.txt`）与 CubeMX 自带 CMake 工程（standalone）都能处理 |
| 固定调试产物 | 选中的 ELF 始终发布为 `build/Debug/firmware.elf`，F5 和烧录任务不用改路径 |
| 烧录 | ST-Link / 板载 CMSIS-DAP 两种方式，OpenOCD 自动按芯片系列选 target |
| 调试 | cortex-debug + SVD，可在 VS Code 里看外设寄存器、内存 |
| CI | GitHub Actions 用 `arm-none-eabi-gcc` 编译示例工程，防止构建链退化 |
| 零系统依赖 | 工具链路径写在工作区配置里，不要求改全局 PATH |

## 快速开始

### 1. 准备工具链

默认按 **STM32CubeIDE 安装到 `C:\ST`** 的目录结构查找：

```
C:\ST\gcc-arm\bin\arm-none-eabi-gcc.exe
C:\ST\tools\cmake\bin\cmake.exe
C:\ST\tools\ninja\ninja.exe
C:\ST\openocd\bin\openocd.exe
C:\ST\svd\STM32F103.svd
```

若你的工具链不在 `C:\ST`，设置环境变量即可（PowerShell 脚本与 CMake 都会读取）：

```powershell
setx STM32_TOOLS_ROOT "D:\STM32Toolchain"
```

CMake 侧也可以直接用 `ARM_GCC_ROOT` 指定编译器根目录：

```powershell
$env:ARM_GCC_ROOT = 'C:\ST\gcc-arm'
```

### 2. 打开工作区

```powershell
code stm32-dev-env.code-workspace
```

不要只打开某个子工程目录——构建、IntelliSense、调试都依赖顶层配置。

### 3. 编译

```powershell
cmake --preset debug
cmake --build --preset debug
```

或在 VS Code 里 `Ctrl+Shift+B`。产物：

```
build/Debug/RGB_BREATH.elf|bin|hex|map   # 各工程原始产物
build/Debug/firmware.elf                 # 当前调试目标
```

### 4. 烧录与调试

任务面板（`Ctrl+Shift+P` → `Tasks: Run Task`）里选：

| 任务 | 作用 |
| --- | --- |
| `STM32: 选择工程并编译` | 选工程后只编译该工程（默认构建任务） |
| `STM32: 选择工程并烧录 (ST-Link)` | 编译 → 烧录 → 校验 → 复位 |
| `STM32: 选择工程并烧录 (USB DAP-Link)` | 板载 CMSIS-DAP，免驱 |
| `STM32: 显示固件大小` | 按段显示 RAM / Flash 占用 |
| `STM32: 环境自检` | 检查工具链、工程、调试器、SVD |

命令行等价写法：

```powershell
powershell -File tools\STM32.ps1 list
powershell -File tools\STM32.ps1 build -Project RGB_BREATH
powershell -File tools\STM32.ps1 flash -Project RGB_BREATH -Method stlink
```

## 新增一个工程

1. CubeMX 新建工程，**Toolchain/IDE 选 `STM32CubeIDE`**，生成到本目录的任意子目录（如 `LED/`）；
2. 在该目录新建 `CMakeLists.txt`，只写这几行：

```cmake
stm32_cube_project(MyProject
  PROJECT_DIR   "${CMAKE_CURRENT_SOURCE_DIR}"
  FAMILY        STM32F1xx
  DEVICE        STM32F103xB
  MCU           cortex-m3
  LINKER_SCRIPT "${CMAKE_CURRENT_SOURCE_DIR}/STM32F103C8TX_FLASH.ld")
```

3. 重新运行 `cmake --preset debug`，工程会被自动发现。

`FAMILY` 决定 `Drivers/` 目录名与 CMSIS 路径；`DEVICE` 是编译宏（如 `STM32G431xx`）；带 FPU 时追加 `FPU fpv4-sp-d16 FLOAT_ABI hard`。

## 目录结构

```
stm32-dev-env/
├─ CMakeLists.txt                 # 顶层：自动发现工程、发布 firmware.elf
├─ CMakePresets.json              # debug / release 预设
├─ cmake/
│  ├─ arm-none-eabi-gcc.cmake     # 交叉编译工具链文件
│  └─ stm32-cube-project.cmake    # 通用 CubeMX 工程构建函数
├─ tools/                         # 工程选择 / 编译 / 烧录 / 环境自检
├─ .vscode/                       # tasks、launch、cpptools 配置
├─ examples/RGB_BREATH/           # F103C8T6 示例工程
└─ .github/workflows/build.yml    # CI：编译验证
```

## 已验证

- 2026-12-13，`examples/RGB_BREATH` 在 Windows + GNU Arm GCC 13.3 下构建通过：

  ```
  RAM   1656 B / 20 KB  (8.09%)
  FLASH 8172 B / 64 KB  (12.47%)
  ```

- CI 使用 Ubuntu 的 `gcc-arm-none-eabi`，并加 `-DSTM32_USE_NANO=OFF` 改用标准 newlib，避免依赖单独的 newlib-nano 包。
- 烧录与调试链路需要真实硬件，未纳入 CI。

## 平台限制

- 烧录/调试脚本是 Windows PowerShell + OpenOCD；Linux / macOS 目前只保证 CMake 构建可用。
- 工具链默认路径为 `C:\ST`，其他位置请设置 `STM32_TOOLS_ROOT`。
- `printf` 的 `%f` 默认不可用（newlib-nano），需要时在工程里加 `-u _printf_float`。

## 许可

本仓库的构建脚本、CMake 配置与文档使用 MIT License。
`examples/` 下的 CMSIS 与 STM32 HAL 驱动版权归 STMicroelectronics，遵循其各自许可证。
