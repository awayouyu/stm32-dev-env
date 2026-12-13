# =============================================================================
#  vscode_STM32workspace 顶层构建（通用 STM32 工作区）
#
#  - 自动发现子目录中的 CMakeLists.txt，并在同一个构建目录里生成所有工程；
#  - 自动把「默认调试目标」的 ELF 复制为 build/<配置>/firmware.elf，
#    这样 .vscode/launch.json 与烧录任务无需写死某个工程名；
#  - 新增 STM32 工程：把 CubeMX 工程放进一个子目录，并参照 README 的模板
#    写一个 6 行的 CMakeLists.txt 即可。
#
#  常用命令：
#    cmake --preset debug
#    cmake --build --preset debug
#    cmake --preset debug -DSTM32_ACTIVE_TARGET=UnderLED   # 指定调试目标
# =============================================================================
cmake_minimum_required(VERSION 3.22)

project(vscode_STM32workspace LANGUAGES C ASM)

# 生成 compile_commands.json，供 cpptools / clangd 做精确的 IntelliSense
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)

list(APPEND CMAKE_MODULE_PATH "${CMAKE_CURRENT_SOURCE_DIR}/cmake")
include(stm32-cube-project)

# 不参与构建的目录（相对路径前缀）
set(_excluded_prefixes "build" "cmake" "tools" ".vscode" ".git" "dsh-plugins")

set(_project_dirs "")

# 1) 直接子目录中的显式工程：有 CMakeLists.txt 且不是 CubeMX 工程（无 .ioc）
file(GLOB _candidate_dirs
  LIST_DIRECTORIES true
  RELATIVE "${CMAKE_CURRENT_SOURCE_DIR}"
  "${CMAKE_CURRENT_SOURCE_DIR}/*")
foreach(_dir IN LISTS _candidate_dirs)
  if(IS_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/${_dir}"
     AND EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/${_dir}/CMakeLists.txt")
    file(GLOB _dir_iocs "${CMAKE_CURRENT_SOURCE_DIR}/${_dir}/*.ioc")
    if(NOT _dir_iocs)
      list(APPEND _project_dirs "${_dir}")
    endif()
  endif()
endforeach()

# 2) 任意深度的 CubeMX 工程：以 .ioc 为标志
#    使用统一模板（含 stm32_cube_project）的进入统一构建；
#    CubeMX 自带 CMake 工具链生成的工程由 tools/STM32.ps1 单独构建，避免两套工具链互相污染。
file(GLOB_RECURSE _ioc_files
  LIST_DIRECTORIES false
  CONFIGURE_DEPENDS
  "${CMAKE_CURRENT_SOURCE_DIR}/*.ioc")
foreach(_ioc IN LISTS _ioc_files)
  get_filename_component(_dir "${_ioc}" DIRECTORY)
  file(RELATIVE_PATH _rel "${CMAKE_CURRENT_SOURCE_DIR}" "${_dir}")
  set(_skip FALSE)
  foreach(_prefix IN LISTS _excluded_prefixes)
    if(_rel STREQUAL _prefix OR _rel MATCHES "^${_prefix}(/|$)")
      set(_skip TRUE)
      break()
    endif()
  endforeach()
  if(_skip)
    continue()
  endif()

  if(EXISTS "${_dir}/CMakeLists.txt")
    file(READ "${_dir}/CMakeLists.txt" _cmake_text)
    string(FIND "${_cmake_text}" "stm32_cube_project(" _helper_pos)
    if(_helper_pos GREATER -1)
      list(APPEND _project_dirs "${_rel}")
    else()
      message(STATUS
        "独立 CMake 工程 ${_rel}：由 tools/STM32.ps1 单独构建（CubeMX 的 CMake 工具链），"
        "不进入统一构建")
    endif()
  else()
    message(WARNING
      "发现 CubeMX 工程 ${_rel}，但该目录没有 CMakeLists.txt，已跳过。"
      "请按 README.md 的模板在该目录新建 CMakeLists.txt（6 行即可）。")
  endif()
endforeach()

if(_project_dirs)
  list(REMOVE_DUPLICATES _project_dirs)
  list(SORT _project_dirs)
endif()

foreach(_dir IN LISTS _project_dirs)
  message(STATUS "发现 STM32 工程：${_dir}")
  add_subdirectory("${CMAKE_CURRENT_SOURCE_DIR}/${_dir}")
endforeach()

# 各工程 CMakeLists.txt 通过 stm32_cube_project() 注册目标
get_property(STM32_TARGETS GLOBAL PROPERTY STM32_PROJECT_TARGETS)

set(STM32_ACTIVE_TARGET "" CACHE STRING
  "调试/烧录默认使用的工程目标；留空则自动选择第一个工程")

list(LENGTH STM32_TARGETS _target_count)
if(_target_count GREATER 0)
  if(NOT STM32_ACTIVE_TARGET)
    list(GET STM32_TARGETS 0 STM32_ACTIVE_TARGET)
  elseif(NOT STM32_ACTIVE_TARGET IN_LIST STM32_TARGETS)
    message(WARNING
      "STM32_ACTIVE_TARGET=${STM32_ACTIVE_TARGET} 已不存在（工程改名或删除？），"
      "改用第一个工程。")
    list(GET STM32_TARGETS 0 STM32_ACTIVE_TARGET)
  endif()
  set(STM32_ACTIVE_TARGET "${STM32_ACTIVE_TARGET}" CACHE STRING
    "调试/烧录默认使用的工程目标；留空则自动选择第一个工程" FORCE)

  # 固定的调试/烧录文件：build/<Debug|Release>/firmware.elf
  add_custom_target(firmware ALL
    COMMAND "${CMAKE_COMMAND}" -E copy_if_different
            "$<TARGET_FILE:${STM32_ACTIVE_TARGET}>"
            "${CMAKE_BINARY_DIR}/firmware.elf"
    DEPENDS ${STM32_ACTIVE_TARGET}
    COMMENT "生成调试固件 firmware.elf ← ${STM32_ACTIVE_TARGET}.elf"
    VERBATIM)

  message(STATUS "默认调试/烧录目标：${STM32_ACTIVE_TARGET} → ${CMAKE_BINARY_DIR}/firmware.elf")
  if(_target_count GREATER 1)
    message(STATUS "可用目标：${STM32_TARGETS}（用 -DSTM32_ACTIVE_TARGET=<目标名> 切换）")
  endif()
else()
  message(WARNING
    "当前工作区还没有 STM32 工程。把 CubeMX 工程放入子目录，并按 README.md 的模板添加 "
    "CMakeLists.txt，然后重新运行「STM32: 配置 (Debug)」。")
endif()

message(STATUS "构建类型：${CMAKE_BUILD_TYPE}")
