cmake_minimum_required(VERSION 3.18.1)
project(sshbridge LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

include(ExternalProject)

set(THIRD_PARTY_DIR "${CMAKE_CURRENT_LIST_DIR}/third_party")
set(VENDOR_SOURCE_DIR "${CMAKE_CURRENT_BINARY_DIR}/third_party/source")
set(LIBSSH2_SOURCE_DIR "${VENDOR_SOURCE_DIR}/libssh2-1.11.1")
set(OPENSSL_SOURCE_DIR "${VENDOR_SOURCE_DIR}/openssl-3.5.10")
if(NOT EXISTS "${LIBSSH2_SOURCE_DIR}/CMakeLists.txt")
  file(ARCHIVE_EXTRACT
    INPUT "${THIRD_PARTY_DIR}/dist/libssh2-1.11.1.tar.gz"
    DESTINATION "${VENDOR_SOURCE_DIR}")
endif()
if(NOT EXISTS "${OPENSSL_SOURCE_DIR}/Configure")
  file(ARCHIVE_EXTRACT
    INPUT "${THIRD_PARTY_DIR}/dist/openssl-3.5.10.tar.gz"
    DESTINATION "${VENDOR_SOURCE_DIR}")
endif()
# Git for Windows ships a deliberately minimal Perl runtime. The OpenSSL
# configdata.pm script imports Pod::Usage only for its interactive help path;
# this build invokes the script only with no arguments to emit build files.
file(READ "${OPENSSL_SOURCE_DIR}/configdata.pm.in" OPENSSL_CONFIGDATA_TEMPLATE)
string(REPLACE "    use Pod::Usage;\n" "    # Pod::Usage is only needed for the interactive configdata help path.\n"
  OPENSSL_CONFIGDATA_TEMPLATE "${OPENSSL_CONFIGDATA_TEMPLATE}")
file(WRITE "${OPENSSL_SOURCE_DIR}/configdata.pm.in" "${OPENSSL_CONFIGDATA_TEMPLATE}")
set(PERL5_VENDOR_ROOT "${VENDOR_SOURCE_DIR}/perl5")
string(SUBSTRING "${PERL5_VENDOR_ROOT}" 0 1 PERL5_VENDOR_DRIVE)
string(TOLOWER "${PERL5_VENDOR_DRIVE}" PERL5_VENDOR_DRIVE)
string(SUBSTRING "${PERL5_VENDOR_ROOT}" 2 -1 PERL5_VENDOR_REMAINDER)
set(PERL5_VENDOR_PERL_PATH "/${PERL5_VENDOR_DRIVE}${PERL5_VENDOR_REMAINDER}")
string(REPLACE "\\" "/" PERL5_VENDOR_PERL_PATH "${PERL5_VENDOR_PERL_PATH}")
if(NOT EXISTS "${PERL5_VENDOR_ROOT}/Locale/Maketext/Simple.pm"
    OR NOT EXISTS "${PERL5_VENDOR_ROOT}/ExtUtils/MakeMaker.pm")
  file(MAKE_DIRECTORY "${PERL5_VENDOR_ROOT}")
  file(ARCHIVE_EXTRACT
    INPUT "${THIRD_PARTY_DIR}/dist/Locale-Maketext-Simple-0.21.tar.gz"
    DESTINATION "${PERL5_VENDOR_ROOT}")
  file(ARCHIVE_EXTRACT
    INPUT "${THIRD_PARTY_DIR}/dist/Locale-Maketext-1.33.tar.gz"
    DESTINATION "${PERL5_VENDOR_ROOT}")
  file(ARCHIVE_EXTRACT
    INPUT "${THIRD_PARTY_DIR}/dist/ExtUtils-MakeMaker-7.70.tar.gz"
    DESTINATION "${PERL5_VENDOR_ROOT}")
  file(COPY "${PERL5_VENDOR_ROOT}/Locale-Maketext-Simple-0.21/lib/Locale"
    DESTINATION "${PERL5_VENDOR_ROOT}")
  file(COPY "${PERL5_VENDOR_ROOT}/Locale-Maketext-1.33/lib/Locale"
    DESTINATION "${PERL5_VENDOR_ROOT}")
  file(COPY "${PERL5_VENDOR_ROOT}/ExtUtils-MakeMaker-7.70/lib/ExtUtils"
    DESTINATION "${PERL5_VENDOR_ROOT}")
endif()
if(NOT EXISTS "${LIBSSH2_SOURCE_DIR}/CMakeLists.txt" OR NOT EXISTS "${OPENSSL_SOURCE_DIR}/Configure")
  message(FATAL_ERROR "Could not extract the pinned native dependency sources")
endif()

set(DEV_ECO_SDK "$ENV{DEVECO_SDK_HOME}")
if(DEV_ECO_SDK STREQUAL "")
  message(FATAL_ERROR "Set DEVECO_SDK_HOME to the installed HarmonyOS SDK directory")
endif()
file(TO_CMAKE_PATH "${DEV_ECO_SDK}" DEV_ECO_SDK)
set(OHOS_NATIVE_DIR "${DEV_ECO_SDK}/default/openharmony/native")
set(OHOS_SYSROOT "${OHOS_NATIVE_DIR}/sysroot")
set(OHOS_BUILD_TOOLS "${OHOS_NATIVE_DIR}/build-tools/cmake/bin")
set(NINJA_EXECUTABLE "${OHOS_BUILD_TOOLS}/ninja.exe")
if(NOT EXISTS "${NINJA_EXECUTABLE}")
  set(NINJA_EXECUTABLE "${OHOS_BUILD_TOOLS}/ninja")
endif()
find_program(PERL_EXECUTABLE NAMES perl.exe perl HINTS "C:/Program Files/Git/usr/bin" REQUIRED)
find_program(SH_EXECUTABLE NAMES sh.exe sh HINTS "C:/Program Files/Git/usr/bin" REQUIRED)
find_program(GNU_MAKE_EXECUTABLE NAMES make.exe make gmake.exe gmake)
find_program(CYGPATH_EXECUTABLE NAMES cygpath.exe cygpath HINTS "C:/Program Files/Git/usr/bin" REQUIRED)
if(NOT EXISTS "${NINJA_EXECUTABLE}")
  message(FATAL_ERROR "Could not find DevEco's Ninja executable: ${NINJA_EXECUTABLE}")
endif()
if(NOT GNU_MAKE_EXECUTABLE)
  message(FATAL_ERROR "OpenSSL's OHOS target needs GNU Make 4.4 or newer; install make.exe and add it to PATH")
endif()
function(to_msys_short_path INPUT_PATH OUTPUT_VARIABLE)
  execute_process(
    COMMAND "${CYGPATH_EXECUTABLE}" -ms "${INPUT_PATH}"
    OUTPUT_VARIABLE SHORT_PATH
    OUTPUT_STRIP_TRAILING_WHITESPACE
    RESULT_VARIABLE CYGPATH_RESULT)
  if(NOT CYGPATH_RESULT EQUAL 0 OR SHORT_PATH STREQUAL "")
    message(FATAL_ERROR "Could not convert toolchain path to a space-free MSYS path: ${INPUT_PATH}")
  endif()
  set(${OUTPUT_VARIABLE} "${SHORT_PATH}" PARENT_SCOPE)
endfunction()

to_msys_short_path("${CMAKE_C_COMPILER}" OPENSSL_CC)
to_msys_short_path("${CMAKE_AR}" OPENSSL_AR)
to_msys_short_path("${CMAKE_RANLIB}" OPENSSL_RANLIB)
to_msys_short_path("${PERL_EXECUTABLE}" OPENSSL_PERL)
to_msys_short_path("${SH_EXECUTABLE}" OPENSSL_SHELL)
to_msys_short_path("${OHOS_SYSROOT}" OPENSSL_SYSROOT)
get_filename_component(GIT_USR_BIN "${SH_EXECUTABLE}" DIRECTORY)
to_msys_short_path("${GIT_USR_BIN}" OPENSSL_HOST_TOOLS)

if(CMAKE_SYSTEM_PROCESSOR MATCHES "^(aarch64|arm64|ARM64)$")
  set(OHOS_TRIPLE "aarch64-linux-ohos")
  set(OPENSSL_TARGET "linux-aarch64")
  set(OPENSSL_ARCHIVE "${CMAKE_STATIC_LIBRARY_PREFIX}crypto${CMAKE_STATIC_LIBRARY_SUFFIX}")
elseif(CMAKE_SYSTEM_PROCESSOR MATCHES "^(x86_64|AMD64|amd64)$")
  set(OHOS_TRIPLE "x86_64-linux-ohos")
  set(OPENSSL_TARGET "linux-x86_64")
  set(OPENSSL_ARCHIVE "${CMAKE_STATIC_LIBRARY_PREFIX}crypto${CMAKE_STATIC_LIBRARY_SUFFIX}")
else()
  message(FATAL_ERROR "Unsupported HarmonyOS native ABI: ${CMAKE_SYSTEM_PROCESSOR}")
endif()

set(OPENSSL_PREFIX "${CMAKE_CURRENT_BINARY_DIR}/third_party/openssl")
set(OPENSSL_BUILD_DIR "${CMAKE_CURRENT_BINARY_DIR}/third_party/openssl-build")
set(LIBSSH2_PREFIX "${CMAKE_CURRENT_BINARY_DIR}/third_party/libssh2")
set(OPENSSL_CRYPTO_LIBRARY "${OPENSSL_PREFIX}/lib/${OPENSSL_ARCHIVE}")
set(OPENSSL_SSL_LIBRARY "${OPENSSL_PREFIX}/lib/${CMAKE_STATIC_LIBRARY_PREFIX}ssl${CMAKE_STATIC_LIBRARY_SUFFIX}")
set(LIBSSH2_ARCHIVE "${LIBSSH2_PREFIX}/lib/${CMAKE_STATIC_LIBRARY_PREFIX}ssh2${CMAKE_STATIC_LIBRARY_SUFFIX}")
set(OPENSSL_CFLAGS "--target=${OHOS_TRIPLE} --sysroot=${OPENSSL_SYSROOT} -D__MUSL__ -fPIC")
set(OPENSSL_ENV
  "CC=${OPENSSL_CC}"
  "AR=${OPENSSL_AR}"
  "RANLIB=${OPENSSL_RANLIB}"
  "CFLAGS=${OPENSSL_CFLAGS}"
  "PERL=${OPENSSL_PERL}"
  "PERL5LIB=${PERL5_VENDOR_PERL_PATH}"
  "SHELL=${OPENSSL_SHELL}"
  "PATH=${OPENSSL_HOST_TOOLS}")

ExternalProject_Add(openssl_external
  SOURCE_DIR "${OPENSSL_SOURCE_DIR}"
  BINARY_DIR "${OPENSSL_BUILD_DIR}"
  CONFIGURE_COMMAND "${CMAKE_COMMAND}" -E env ${OPENSSL_ENV}
    "${PERL_EXECUTABLE}" "${OPENSSL_SOURCE_DIR}/Configure" "${OPENSSL_TARGET}"
    no-shared no-tests no-apps no-docs no-legacy
    "--prefix=${OPENSSL_PREFIX}" "--libdir=lib" "--openssldir=${OPENSSL_PREFIX}/ssl"
  BUILD_COMMAND "${CMAKE_COMMAND}" -E env
    "SHELL=${OPENSSL_SHELL}" "PERL=${OPENSSL_PERL}" "PERL5LIB=${PERL5_VENDOR_PERL_PATH}"
    "PATH=${OPENSSL_HOST_TOOLS}"
    "${GNU_MAKE_EXECUTABLE}" -j4
  INSTALL_COMMAND "${CMAKE_COMMAND}" -E env
    "SHELL=${OPENSSL_SHELL}" "PERL=${OPENSSL_PERL}" "PERL5LIB=${PERL5_VENDOR_PERL_PATH}"
    "PATH=${OPENSSL_HOST_TOOLS}"
    "${GNU_MAKE_EXECUTABLE}" install_sw
  BUILD_BYPRODUCTS "${OPENSSL_CRYPTO_LIBRARY}" "${OPENSSL_SSL_LIBRARY}")

ExternalProject_Add(libssh2_external
  DEPENDS openssl_external
  SOURCE_DIR "${LIBSSH2_SOURCE_DIR}"
  BINARY_DIR "${CMAKE_CURRENT_BINARY_DIR}/third_party/libssh2-build-${OHOS_TRIPLE}"
  CMAKE_ARGS
    "-DCMAKE_BUILD_TYPE=Release"
    "-DCMAKE_MAKE_PROGRAM=${NINJA_EXECUTABLE}"
    "-DCMAKE_SYSTEM_NAME=${CMAKE_SYSTEM_NAME}"
    "-DCMAKE_TOOLCHAIN_FILE=${CMAKE_TOOLCHAIN_FILE}"
    "-DCMAKE_OHOS_ARCH_ABI=${CMAKE_OHOS_ARCH_ABI}"
    "-DOHOS_ARCH=${OHOS_ARCH}"
    "-DOHOS_SDK_NATIVE=${OHOS_NATIVE_DIR}"
    "-DHMOS_SDK_NATIVE=${HMOS_SDK_NATIVE}"
    "-DCMAKE_C_COMPILER=${CMAKE_C_COMPILER}"
    "-DCMAKE_CXX_COMPILER=${CMAKE_CXX_COMPILER}"
    "-DCMAKE_SYSROOT=${OHOS_SYSROOT}"
    "-DCMAKE_FIND_ROOT_PATH=${OHOS_SYSROOT}"
    "-DCMAKE_INSTALL_PREFIX=${LIBSSH2_PREFIX}"
    "-DCMAKE_INSTALL_LIBDIR=lib"
    "-DCMAKE_POSITION_INDEPENDENT_CODE=ON"
    "-DBUILD_SHARED_LIBS=OFF"
    "-DBUILD_STATIC_LIBS=ON"
    "-DBUILD_TESTING=OFF"
    "-DCRYPTO_BACKEND=OpenSSL"
    "-DOPENSSL_ROOT_DIR=${OPENSSL_PREFIX}"
    "-DOPENSSL_USE_STATIC_LIBS=TRUE"
    "-DOPENSSL_INCLUDE_DIR=${OPENSSL_PREFIX}/include"
    "-DOPENSSL_CRYPTO_LIBRARY=${OPENSSL_CRYPTO_LIBRARY}"
  BUILD_COMMAND "${CMAKE_COMMAND}" --build <BINARY_DIR> --config Release --target libssh2_static
  INSTALL_COMMAND "${CMAKE_COMMAND}" --install <BINARY_DIR> --config Release
  BUILD_BYPRODUCTS "${LIBSSH2_ARCHIVE}")

find_library(NAPI_LIBRARY ace_napi.z
  PATHS "${OHOS_SYSROOT}/usr/lib/${OHOS_TRIPLE}" NO_DEFAULT_PATH REQUIRED)

add_library(sshbridge SHARED
  ssh/SshBridge.cpp
  ssh/SshConnection.cpp
  ssh/SftpOperations.cpp)
add_dependencies(sshbridge libssh2_external)
target_include_directories(sshbridge PRIVATE
  "${OPENSSL_PREFIX}/include"
  "${LIBSSH2_PREFIX}/include")
target_link_libraries(sshbridge PRIVATE
  "${LIBSSH2_ARCHIVE}"
  "${OPENSSL_SSL_LIBRARY}"
  "${OPENSSL_CRYPTO_LIBRARY}"
  "${NAPI_LIBRARY}"
  dl)
target_compile_options(sshbridge PRIVATE -Wall -Wextra -Werror=return-type)
