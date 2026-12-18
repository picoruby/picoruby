#ifndef GRAPHEME_H
#define GRAPHEME_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

/* The end of the extended grapheme cluster that starts at byte offset
 * pos of s, pos < len. With bytes, a byte is one unit. Has the type
 * regex_grapheme_end_fn of regex_engine.h. */
size_t grapheme_end(const uint8_t *s, size_t len, size_t pos, bool bytes);

#endif /* GRAPHEME_H */
