cmake_minimum_required(VERSION 3.20)
project(AutoClicker LANGUAGES CXX RC)

if(NOT WIN32)
    message(FATAL_ERROR "Windows 版本只能在 Windows 上构建")
endif()

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

if(MSVC)
    # 静态链接 C/C++ 运行库，目标机器无需安装 VC++ 运行库
    set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")
endif()

add_executable(AutoClicker WIN32
    main.cpp
    ClickerEngine.cpp
    resource.rc
)

target_include_directories(AutoClicker PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")

target_compile_definitions(AutoClicker PRIVATE
    UNICODE
    _UNICODE
    WINVER=0x0A00
    _WIN32_WINNT=0x0A00
    NOMINMAX
)

target_link_libraries(AutoClicker PRIVATE
    user32
    gdi32
    comctl32
    winmm
)

if(MSVC)
    target_compile_options(AutoClicker PRIVATE /utf-8 /W4 /permissive- /EHsc)
    # 资源中已嵌入 app.manifest，禁用链接器自动生成 manifest 避免重复
    target_link_options(AutoClicker PRIVATE /MANIFEST:NO)
else()
    target_compile_options(AutoClicker PRIVATE -Wall -Wextra)
    target_link_options(AutoClicker PRIVATE -municode -mwindows -static -static-libgcc -static-libstdc++)
endif()
