#ifndef PROPERTY_H
#define PROPERTY_H

#include "regex_engine.h"

/* Calls add with the ranges of the character property that the n bytes
 * at name spell. False for a name it does not know. Has the type
 * regex_property_fn of regex_engine.h. */
bool property_ranges(const char *name, size_t n, regex_range_fn add, void *ctx);

#endif /* PROPERTY_H */
