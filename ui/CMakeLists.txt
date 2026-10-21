cmake_minimum_required(VERSION 3.16)
project(kr260-ui CXX)

# Dear ImGui sources (Buildroot's imgui package installs them to staging)
set(IMGUI_DIR "" CACHE PATH "Dear ImGui source directory")
if(NOT EXISTS "${IMGUI_DIR}/imgui.h")
  message(FATAL_ERROR "IMGUI_DIR (${IMGUI_DIR}) does not contain imgui.h")
endif()

find_package(PkgConfig REQUIRED)
pkg_check_modules(SDL2 REQUIRED IMPORTED_TARGET sdl2)
pkg_check_modules(GLES REQUIRED IMPORTED_TARGET glesv2)

add_executable(kr260-ui
  main.cpp
  pclink.cpp
  r5link.cpp
  ${IMGUI_DIR}/imgui.cpp
  ${IMGUI_DIR}/imgui_draw.cpp
  ${IMGUI_DIR}/imgui_tables.cpp
  ${IMGUI_DIR}/imgui_widgets.cpp
  ${IMGUI_DIR}/imgui_demo.cpp
  ${IMGUI_DIR}/backends/imgui_impl_sdl2.cpp
  ${IMGUI_DIR}/backends/imgui_impl_opengl3.cpp
)
target_include_directories(kr260-ui PRIVATE ${IMGUI_DIR} ${IMGUI_DIR}/backends)
# The Mali-400 only does OpenGL ES 2.0
target_compile_definitions(kr260-ui PRIVATE IMGUI_IMPL_OPENGL_ES2)
target_compile_features(kr260-ui PRIVATE cxx_std_17)
target_link_libraries(kr260-ui PRIVATE PkgConfig::SDL2 PkgConfig::GLES)

install(TARGETS kr260-ui RUNTIME DESTINATION bin)
