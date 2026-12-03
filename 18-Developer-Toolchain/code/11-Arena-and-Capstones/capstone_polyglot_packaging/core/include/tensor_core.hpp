#pragma once

#if defined(_WIN32) || defined(__CYGWIN__)
  #if defined(TENSOR_CORE_EXPORTS)
    #define TENSOR_CORE_API __declspec(dllexport)
  #else
    #define TENSOR_CORE_API __declspec(dllimport)
  #endif
#else
  #if defined(TENSOR_CORE_EXPORTS)
    #define TENSOR_CORE_API __attribute__((visibility("default")))
  #else
    #define TENSOR_CORE_API
  #endif
#endif

extern "C" {
    TENSOR_CORE_API int tensor_core_version_major(void);
    TENSOR_CORE_API int tensor_core_version_minor(void);
    TENSOR_CORE_API int tensor_core_version_patch(void);
    TENSOR_CORE_API int tensor_core_add(int a, int b);
}
