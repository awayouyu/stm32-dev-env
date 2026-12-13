# =============================================================================
#  通用 STM32CubeMX 工程构建函数
#
#  约定工程目录结构（CubeMX 生成的标准结构）：
#    <PROJECT_DIR>/
#      Core/Src/*.c            用户与 CubeMX 生成的源码
#      Core/Startup/*.s        启动文件
#      Core/Inc/               头文件
#      Drivers/<FAMILY>_HAL_Driver/{Inc,Src}
#      Drivers/CMSIS/{Include,Device/ST/<FAMILY>/Include}
#      <LINKER_SCRIPT>         链接脚本
#
#  用法：
#    stm32_cube_project(<target>
#      PROJECT_DIR   <工程目录>
#      FAMILY        STM32F1xx
#      DEVICE        STM32F103xB
#      MCU           cortex-m3
#      LINKER_SCRIPT <xxx.ld>
#      [FPU fpv4-sp-d16] [FLOAT_ABI soft|hard]
#      [DEFINES ...] [EXTRA_SOURCES ...] [EXTRA_INCLUDE_DIRS ...])
# =============================================================================
include_guard(GLOBAL)

# 使用 newlib-nano 链接（体积更小）；CI 上没有 nano 包时可 -DSTM32_USE_NANO=OFF
set(STM32_USE_NANO ON CACHE BOOL "使用 newlib-nano（--specs=nano.specs）")

function(stm32_cube_project TARGET)
  cmake_parse_arguments(PARSE_ARGV 1 ARG
    ""
    "PROJECT_DIR;FAMILY;DEVICE;MCU;LINKER_SCRIPT;FPU;FLOAT_ABI"
    "DEFINES;EXTRA_SOURCES;EXTRA_INCLUDE_DIRS")

  foreach(_required PROJECT_DIR FAMILY DEVICE MCU LINKER_SCRIPT)
    if(NOT ARG_${_required})
      message(FATAL_ERROR "stm32_cube_project(${TARGET})：缺少参数 ${_required}")
    endif()
  endforeach()

  set(_root "${ARG_PROJECT_DIR}")
  if(NOT EXISTS "${_root}/Core")
    message(FATAL_ERROR "stm32_cube_project(${TARGET})：${_root} 不是 CubeMX 工程（缺少 Core 目录）")
  endif()
  if(NOT EXISTS "${ARG_LINKER_SCRIPT}")
    message(FATAL_ERROR "stm32_cube_project(${TARGET})：找不到链接脚本 ${ARG_LINKER_SCRIPT}")
  endif()

  set(_float_abi "soft")
  if(ARG_FLOAT_ABI)
    set(_float_abi "${ARG_FLOAT_ABI}")
  endif()

  set(_cpu_flags -mcpu=${ARG_MCU} -mthumb -mfloat-abi=${_float_abi})
  if(ARG_FPU)
    list(APPEND _cpu_flags -mfpu=${ARG_FPU})
  endif()

  file(GLOB _core_sources    CONFIGURE_DEPENDS "${_root}/Core/Src/*.c")
  file(GLOB _startup_sources CONFIGURE_DEPENDS "${_root}/Core/Startup/*.s")
  file(GLOB _hal_sources     CONFIGURE_DEPENDS "${_root}/Drivers/${ARG_FAMILY}_HAL_Driver/Src/*.c")

  if(NOT _core_sources)
    message(FATAL_ERROR "stm32_cube_project(${TARGET})：${_root}/Core/Src 下没有 .c 文件")
  endif()
  if(NOT _startup_sources)
    set(_has_startup FALSE)
    foreach(_extra IN LISTS ARG_EXTRA_SOURCES)
      if(_extra MATCHES "\\.(s|S|asm)$")
        set(_has_startup TRUE)
      endif()
    endforeach()
    if(NOT _has_startup)
      message(WARNING "stm32_cube_project(${TARGET})：没有找到启动文件（Core/Startup/*.s），也未在 EXTRA_SOURCES 中提供 .s")
    endif()
  endif()

  add_executable(${TARGET}
    ${_core_sources}
    ${_hal_sources}
    ${_startup_sources}
    ${ARG_EXTRA_SOURCES})

  target_include_directories(${TARGET} PRIVATE
    "${_root}/Core/Inc"
    "${_root}/Drivers/${ARG_FAMILY}_HAL_Driver/Inc"
    "${_root}/Drivers/${ARG_FAMILY}_HAL_Driver/Inc/Legacy"
    "${_root}/Drivers/CMSIS/Device/ST/${ARG_FAMILY}/Include"
    "${_root}/Drivers/CMSIS/Include"
    ${ARG_EXTRA_INCLUDE_DIRS})

  target_compile_definitions(${TARGET} PRIVATE
    USE_HAL_DRIVER
    ${ARG_DEVICE}
    ${ARG_DEFINES})

  target_compile_options(${TARGET} PRIVATE
    ${_cpu_flags}
    -Wall
    -fdata-sections
    -ffunction-sections
    # 启动文件 .s 允许使用 C 预处理器（CubeMX 重新生成后仍兼容）
    $<$<COMPILE_LANGUAGE:ASM>:-x>
    $<$<COMPILE_LANGUAGE:ASM>:assembler-with-cpp>
    $<$<CONFIG:Debug>:-O0>
    $<$<CONFIG:Debug>:-g3>
    $<$<CONFIG:Debug>:-DDEBUG>
    $<$<NOT:$<CONFIG:Debug>>:-O2>)

  set_target_properties(${TARGET} PROPERTIES
    C_STANDARD 11
    C_STANDARD_REQUIRED ON
    C_EXTENSIONS ON
    RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}"
    SUFFIX ".elf"
    LINK_DEPENDS "${ARG_LINKER_SCRIPT}")

  target_link_options(${TARGET} PRIVATE
    ${_cpu_flags}
    -T${ARG_LINKER_SCRIPT}
    $<$<BOOL:${STM32_USE_NANO}>:--specs=nano.specs>
    --specs=nosys.specs
    -Wl,--gc-sections
    -Wl,-Map=$<TARGET_FILE_DIR:${TARGET}>/${TARGET}.map
    -Wl,--print-memory-usage)

  target_link_libraries(${TARGET} PRIVATE m)

  # 生成 .bin / .hex，便于 STM32CubeProgrammer 等工具使用
  add_custom_command(TARGET ${TARGET} POST_BUILD
    COMMAND "${CMAKE_OBJCOPY}" -O binary "$<TARGET_FILE:${TARGET}>" "$<TARGET_FILE_DIR:${TARGET}>/${TARGET}.bin"
    COMMAND "${CMAKE_OBJCOPY}" -O ihex   "$<TARGET_FILE:${TARGET}>" "$<TARGET_FILE_DIR:${TARGET}>/${TARGET}.hex"
    COMMAND "${CMAKE_SIZE}" "$<TARGET_FILE:${TARGET}>"
    COMMENT "生成 ${TARGET}.bin / ${TARGET}.hex 并输出尺寸"
    VERBATIM)

  # 注册到全局列表，供顶层选择调试/烧录默认目标
  set_property(GLOBAL APPEND PROPERTY STM32_PROJECT_TARGETS ${TARGET})
endfunction()
