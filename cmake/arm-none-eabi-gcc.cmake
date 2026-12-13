# =============================================================================
#  CMake 工具链文件：GNU Arm Embedded（STM32）
#
#  用法：
#    cmake --preset debug
#  或
#    cmake -B build/Debug -G Ninja -DCMAKE_TOOLCHAIN_FILE=cmake/arm-none-eabi-gcc.cmake
#
#  默认工具链位置：C:/ST/gcc-arm（ST 官方 GNU Tools for STM32）
#  如安装在其他位置，设置环境变量 ARM_GCC_ROOT 或传入
#  -DSTM32_TOOLCHAIN_ROOT=<路径> 覆盖。
# =============================================================================
set(CMAKE_SYSTEM_NAME Generic)
set(CMAKE_SYSTEM_PROCESSOR arm)

if(DEFINED ENV{ARM_GCC_ROOT} AND NOT "$ENV{ARM_GCC_ROOT}" STREQUAL "")
  set(STM32_TOOLCHAIN_ROOT "$ENV{ARM_GCC_ROOT}" CACHE PATH "GNU Arm Embedded 工具链根目录")
else()
  set(STM32_TOOLCHAIN_ROOT "C:/ST/gcc-arm" CACHE PATH "GNU Arm Embedded 工具链根目录")
endif()

if(WIN32)
  set(_stm32_exe ".exe")
else()
  set(_stm32_exe "")
endif()

set(_stm32_bin "${STM32_TOOLCHAIN_ROOT}/bin")

foreach(_tool gcc objcopy size ar ranlib)
  if(NOT EXISTS "${_stm32_bin}/arm-none-eabi-${_tool}${_stm32_exe}")
    message(FATAL_ERROR
      "找不到 arm-none-eabi-${_tool}：${_stm32_bin}\n"
      "请确认 STM32_TOOLCHAIN_ROOT（或环境变量 ARM_GCC_ROOT）指向 GNU Arm 工具链根目录。")
  endif()
endforeach()

set(CMAKE_C_COMPILER   "${_stm32_bin}/arm-none-eabi-gcc${_stm32_exe}")
set(CMAKE_ASM_COMPILER "${_stm32_bin}/arm-none-eabi-gcc${_stm32_exe}")
set(CMAKE_OBJCOPY      "${_stm32_bin}/arm-none-eabi-objcopy${_stm32_exe}")
set(CMAKE_SIZE         "${_stm32_bin}/arm-none-eabi-size${_stm32_exe}")
set(CMAKE_AR           "${_stm32_bin}/arm-none-eabi-ar${_stm32_exe}")
set(CMAKE_RANLIB       "${_stm32_bin}/arm-none-eabi-ranlib${_stm32_exe}")
if(EXISTS "${_stm32_bin}/arm-none-eabi-gdb${_stm32_exe}")
  set(CMAKE_GDB "${_stm32_bin}/arm-none-eabi-gdb${_stm32_exe}")
endif()

# 交叉编译不需要通过链接生成可执行文件来探测编译器
set(CMAKE_TRY_COMPILE_TARGET_TYPE STATIC_LIBRARY)
set(CMAKE_EXECUTABLE_SUFFIX ".elf")

# 不要在宿主机目录里查找库/头文件
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
