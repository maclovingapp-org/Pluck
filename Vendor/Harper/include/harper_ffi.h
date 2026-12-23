// C interface to Harper's grammar checker (Vendor/HarperFFI). Built by script/build_harper.sh.
#ifndef HARPER_FFI_H
#define HARPER_FFI_H

#include <stdint.h>

/// Lints UTF-8 text. Returns a JSON array of lints with UTF-16 offsets, or NULL on failure.
/// dialect: 1 American, 2 Canadian, 3 Australian, 4 British, 5 Indian.
char *harper_lint_json(const char *text, uint32_t dialect);

/// Frees a string returned by harper_lint_json.
void harper_free_string(char *string);

#endif
