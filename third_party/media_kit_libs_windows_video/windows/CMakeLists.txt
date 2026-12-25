# This file is a part of media_kit (https://github.com/media-kit/media-kit).
#
# Copyright © 2021 & onwards, Hitesh Kumar Saini <saini123hitesh@gmail.com>.
# All rights reserved.
# Use of this source code is governed by MIT license that can be found in the LICENSE file.

cmake_minimum_required(VERSION 3.14)

# This option is read by the other packages which are part of package:media_kit.
option(MEDIA_KIT_LIBS_AVAILABLE "package:media_kit libraries are available." ON)

set(PROJECT_NAME "media_kit_libs_windows_video")
project(${PROJECT_NAME} LANGUAGES CXX)

# Deal with MSVC incompatiblity
add_compile_definitions(_DISABLE_CONSTEXPR_MUTEX_CONSTRUCTOR)

# ShowBo: the official newer engine (mpv 0.42.0, FFmpeg 9.1), pinned by its SHA-256. ANGLE is gone: this engine draws
# with Direct3D 11 itself. The folder name carries the version, so an old build folder never keeps the old engine;
# media_kit_video/windows/CMakeLists.txt uses the same name.
set(LIBMPV "mpv-dev-x86_64-20261123-git-b0841e8c4d.7z")
set(LIBMPV_ARCHIVE "${CMAKE_BINARY_DIR}/${LIBMPV}")
set(LIBMPV_SRC "${CMAKE_BINARY_DIR}/libmpv-20261123")

# Downloads only when the file is missing or different.
file(DOWNLOAD
  "https://github.com/media-kit/libmpv-win32-video-cmake/releases/download/20261123/${LIBMPV}"
  "${LIBMPV_ARCHIVE}"
  EXPECTED_HASH SHA256=437191bc801cd6f9f87c24e79a7f4afd117d07f609d196184a031634bcc1dcd3
)
if(NOT EXISTS "${LIBMPV_SRC}/libmpv-2.dll")
  file(MAKE_DIRECTORY "${LIBMPV_SRC}")
  # Windows' own tar: some CMake versions unpack these archives wrongly.
  execute_process(
    COMMAND "$ENV{SystemRoot}/System32/tar.exe" -xf "${LIBMPV_ARCHIVE}"
    WORKING_DIRECTORY "${LIBMPV_SRC}"
    RESULT_VARIABLE LIBMPV_UNPACKED
  )
  if(NOT LIBMPV_UNPACKED EQUAL 0)
    file(REMOVE_RECURSE "${LIBMPV_SRC}")
    message(FATAL_ERROR "Could not unpack ${LIBMPV}.")
  endif()
endif()

set(PLUGIN_NAME "media_kit_libs_windows_video_plugin")

add_library(
  ${PLUGIN_NAME} SHARED
  "include/media_kit_libs_windows_video/media_kit_libs_windows_video_plugin_c_api.h"
  "media_kit_libs_windows_video_plugin_c_api.cpp"
)

apply_standard_settings(${PLUGIN_NAME})

set_target_properties(
  ${PLUGIN_NAME}
  PROPERTIES
  CXX_VISIBILITY_PRESET
  hidden
)
target_compile_definitions(
  ${PLUGIN_NAME}
  PRIVATE
  FLUTTER_PLUGIN_IMPL
)

target_include_directories(
  ${PLUGIN_NAME} INTERFACE
  "${CMAKE_CURRENT_SOURCE_DIR}/include"
)
target_link_libraries(
  ${PLUGIN_NAME}
  PRIVATE
  flutter
  flutter_wrapper_plugin
)

set(
  media_kit_libs_windows_video_bundled_libraries
  "${LIBMPV_SRC}/libmpv-2.dll"
  PARENT_SCOPE
)
