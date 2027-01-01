# argosy-sigil (third_party, pinned): game ids and save units, as sigil.dll.
# One definition for both builds that make it: the app (windows/CMakeLists.txt)
# and the tests' copy (tool/sigil/CMakeLists.txt, run by tool/build_sigil.ps1).
# Set SIGIL_BINARY_DIR before including.
set(SIGIL_SOURCE_DIR "${CMAKE_CURRENT_LIST_DIR}/../third_party/argosy-sigil")
set(SIGIL_BUILD_SHARED ON CACHE BOOL "" FORCE)
set(SIGIL_BUILD_CLI OFF CACHE BOOL "" FORCE)
set(SIGIL_BUILD_TESTS OFF CACHE BOOL "" FORCE)
add_subdirectory("${SIGIL_SOURCE_DIR}" "${SIGIL_BINARY_DIR}")

# sigil v1.0.0's card_ps2.c was built unoptimized: MSVC's optimizer broke its
# PS2 card check. 2.3.0 builds optimized and passes
# test/unit/sigil_ps2_card_restore_test.dart, so the workaround is gone (#330).
