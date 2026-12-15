cmake_minimum_required(VERSION 3.22.1)
project(verbatim_usb C CXX)

# libusb 1.0.27（LGPL-2.1）：獨立的共享函式庫，動態連結
set(LIBUSB ${CMAKE_CURRENT_SOURCE_DIR}/../../../../third_party/libusb)
add_library(usb1.0 SHARED
    ${LIBUSB}/libusb/core.c
    ${LIBUSB}/libusb/descriptor.c
    ${LIBUSB}/libusb/hotplug.c
    ${LIBUSB}/libusb/io.c
    ${LIBUSB}/libusb/sync.c
    ${LIBUSB}/libusb/strerror.c
    ${LIBUSB}/libusb/os/linux_usbfs.c
    ${LIBUSB}/libusb/os/events_posix.c
    ${LIBUSB}/libusb/os/threads_posix.c
    ${LIBUSB}/libusb/os/linux_netlink.c)
target_include_directories(usb1.0 PRIVATE ${LIBUSB}/android ${LIBUSB}/libusb ${LIBUSB}/libusb/os)
target_compile_options(usb1.0 PRIVATE -fvisibility=hidden -pthread -Wno-everything)
target_link_libraries(usb1.0 log)

# Verbatim 的 USB 音訊驅動（JNI）
add_library(verbatim_usb SHARED usb_audio.cpp usb_engine.cpp)
target_include_directories(verbatim_usb PRIVATE ${LIBUSB}/libusb)
target_compile_options(verbatim_usb PRIVATE -Wall -O2)
target_link_libraries(verbatim_usb usb1.0 log)
