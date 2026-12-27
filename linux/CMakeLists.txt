# SPDX-License-Identifier: AGPL-3.0-or-later
cmake_minimum_required(VERSION 3.22)
project(mdview VERSION 1.3.0 LANGUAGES CXX)
include(GNUInstallDirs)
include(CTest)
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)
set(CMAKE_AUTORCC ON)
find_package(Qt6 6.6 REQUIRED COMPONENTS Widgets WebEngineWidgets WebChannel PrintSupport)
find_package(KF6SyntaxHighlighting REQUIRED)

add_library(mdview_ui OBJECT document.cpp document.h editor.cpp editor.h
    typography.cpp typography.h window.cpp window.h resources.qrc)
target_link_libraries(mdview_ui PUBLIC Qt6::Widgets Qt6::WebEngineWidgets Qt6::WebChannel
    Qt6::PrintSupport KF6::SyntaxHighlighting)
target_include_directories(mdview_ui PUBLIC ${CMAKE_CURRENT_SOURCE_DIR})
target_compile_definitions(mdview_ui PUBLIC MDVIEW_VERSION="${PROJECT_VERSION}")
target_compile_options(mdview_ui PRIVATE -Wall -Wextra -Wpedantic)

add_executable(mdview main.cpp)
target_link_libraries(mdview PRIVATE mdview_ui)
install(TARGETS mdview RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR})
install(FILES com.jonerik.mdview.desktop DESTINATION ${CMAKE_INSTALL_DATADIR}/applications)

set(icon_sizes 16 22 24 32 48 64 96 128 256 512)
set(icon_dir "${CMAKE_CURRENT_BINARY_DIR}/icons")
set(icon_files "")
foreach(size IN LISTS icon_sizes)
    list(APPEND icon_files "${icon_dir}/${size}.png")
    install(FILES "${icon_dir}/${size}.png"
        DESTINATION ${CMAKE_INSTALL_DATADIR}/icons/hicolor/${size}x${size}/apps RENAME com.jonerik.mdview.png)
endforeach()
add_executable(render_icons icons/render.cpp)
target_link_libraries(render_icons PRIVATE Qt6::Gui)
add_custom_command(OUTPUT ${icon_files}
    COMMAND render_icons "${CMAKE_CURRENT_SOURCE_DIR}/icons/mdview-small.svg"
        "${CMAKE_CURRENT_SOURCE_DIR}/icons/mdview.svg" "${icon_dir}" ${icon_sizes}
    DEPENDS render_icons icons/mdview-small.svg icons/mdview.svg VERBATIM)
add_custom_target(launcher_icons DEPENDS ${icon_files})
add_dependencies(mdview launcher_icons)
install(FILES icons/mdview.svg DESTINATION ${CMAKE_INSTALL_DATADIR}/icons/hicolor/scalable/apps
        RENAME com.jonerik.mdview.svg)
install(FILES ../LICENSE ../mdview/Editor/THIRD-PARTY-NOTICES.txt ../mdview/Editor/editor.js.LEGAL.txt
        README.md DESTINATION ${CMAKE_INSTALL_DOCDIR})

if(BUILD_TESTING)
    find_package(Qt6 REQUIRED COMPONENTS Test)
    add_executable(mdview_tests tests/tests.cpp)
    target_link_libraries(mdview_tests PRIVATE mdview_ui Qt6::Test)
    add_test(NAME mdview_tests COMMAND mdview_tests)
endif()

# cpack -G DEB determines runtime dependencies from the built executable.
set(CPACK_PACKAGE_VENDOR "Lava Goat Software")
set(CPACK_PACKAGE_CONTACT "mdview contributors")
set(CPACK_PACKAGE_DESCRIPTION_SUMMARY "Markdown reader and editor for KDE Plasma")
set(CPACK_DEBIAN_PACKAGE_SECTION "editors")
set(CPACK_DEBIAN_PACKAGE_SHLIBDEPS ON)
set(CPACK_DEBIAN_PACKAGE_DEPENDS "qt6-svg-plugins")
set(CPACK_DEBIAN_PACKAGE_RECOMMENDS "kf6-breeze-icon-theme, plasma-integration, qt6-wayland")
set(CPACK_DEBIAN_FILE_NAME DEB-DEFAULT)
set(CPACK_STRIP_FILES ON)
include(CPack)
