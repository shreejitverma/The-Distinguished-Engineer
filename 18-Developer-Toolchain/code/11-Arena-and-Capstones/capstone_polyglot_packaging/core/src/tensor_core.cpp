#define TENSOR_CORE_EXPORTS
#include "tensor_core.hpp"

// Deliberately absent from the header and not marked TENSOR_CORE_API.
// With CXX_VISIBILITY_PRESET hidden it must stay out of the dynamic symbol table;
// pipeline.py fails if it shows up there.
int tensor_core_internal_identity(int value) { return value; }

int tensor_core_version_major(void) { return 1; }
int tensor_core_version_minor(void) { return 2; }
int tensor_core_version_patch(void) { return 0; }
int tensor_core_add(int a, int b) { return tensor_core_internal_identity(a) + b; }
