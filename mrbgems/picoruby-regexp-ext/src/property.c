/*
 * property.c -- the codepoints of a character property, for \p{...} of
 * picoruby-regexp: the general categories, and
 * Default_Ignorable_Code_Point.
 *
 * The categories come from property_table.h, which tools/gen_tables.rb
 * generates from the Unicode Character Database.
 */
#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <string.h>

#include "property.h"
#include "property_table.h"

/* the category in the low byte of a run (see tools/gen_tables.rb) */
enum {
  GC_LU, GC_LL, GC_LT, GC_LM, GC_LO, GC_MN, GC_MC, GC_ME, GC_ND, GC_NL,
  GC_NO, GC_PC, GC_PD, GC_PS, GC_PE, GC_PI, GC_PF, GC_PO, GC_SM, GC_SC,
  GC_SK, GC_SO, GC_ZS, GC_ZL, GC_ZP, GC_CC, GC_CF, GC_CS, GC_CO, GC_CN
};

#define BIT(gc) ((uint32_t)1 << (gc))
#define GC_LC (BIT(GC_LU) | BIT(GC_LL) | BIT(GC_LT))
#define GC_L (GC_LC | BIT(GC_LM) | BIT(GC_LO))
#define GC_M (BIT(GC_MN) | BIT(GC_MC) | BIT(GC_ME))
#define GC_N (BIT(GC_ND) | BIT(GC_NL) | BIT(GC_NO))
#define GC_P (BIT(GC_PC) | BIT(GC_PD) | BIT(GC_PS) | BIT(GC_PE) | \
              BIT(GC_PI) | BIT(GC_PF) | BIT(GC_PO))
#define GC_S (BIT(GC_SM) | BIT(GC_SC) | BIT(GC_SK) | BIT(GC_SO))
#define GC_Z (BIT(GC_ZS) | BIT(GC_ZL) | BIT(GC_ZP))
#define GC_C (BIT(GC_CC) | BIT(GC_CF) | BIT(GC_CS) | BIT(GC_CO) | BIT(GC_CN))

/* The names, as normalize() leaves them. `cntrl`, `digit` and `punct`,
 * which are names of a category too, are the ASCII ones of the engine. */
static const struct {
  const char *name;
  uint32_t mask;
} categories[] = {
  {"l", GC_L}, {"letter", GC_L},
  {"lc", GC_LC}, {"casedletter", GC_LC},
  {"lu", BIT(GC_LU)}, {"uppercaseletter", BIT(GC_LU)},
  {"ll", BIT(GC_LL)}, {"lowercaseletter", BIT(GC_LL)},
  {"lt", BIT(GC_LT)}, {"titlecaseletter", BIT(GC_LT)},
  {"lm", BIT(GC_LM)}, {"modifierletter", BIT(GC_LM)},
  {"lo", BIT(GC_LO)}, {"otherletter", BIT(GC_LO)},
  {"m", GC_M}, {"mark", GC_M}, {"combiningmark", GC_M},
  {"mn", BIT(GC_MN)}, {"nonspacingmark", BIT(GC_MN)},
  {"mc", BIT(GC_MC)}, {"spacingmark", BIT(GC_MC)},
  {"me", BIT(GC_ME)}, {"enclosingmark", BIT(GC_ME)},
  {"n", GC_N}, {"number", GC_N},
  {"nd", BIT(GC_ND)}, {"decimalnumber", BIT(GC_ND)},
  {"nl", BIT(GC_NL)}, {"letternumber", BIT(GC_NL)},
  {"no", BIT(GC_NO)}, {"othernumber", BIT(GC_NO)},
  {"p", GC_P}, {"punctuation", GC_P},
  {"pc", BIT(GC_PC)}, {"connectorpunctuation", BIT(GC_PC)},
  {"pd", BIT(GC_PD)}, {"dashpunctuation", BIT(GC_PD)},
  {"ps", BIT(GC_PS)}, {"openpunctuation", BIT(GC_PS)},
  {"pe", BIT(GC_PE)}, {"closepunctuation", BIT(GC_PE)},
  {"pi", BIT(GC_PI)}, {"initialpunctuation", BIT(GC_PI)},
  {"pf", BIT(GC_PF)}, {"finalpunctuation", BIT(GC_PF)},
  {"po", BIT(GC_PO)}, {"otherpunctuation", BIT(GC_PO)},
  {"s", GC_S}, {"symbol", GC_S},
  {"sm", BIT(GC_SM)}, {"mathsymbol", BIT(GC_SM)},
  {"sc", BIT(GC_SC)}, {"currencysymbol", BIT(GC_SC)},
  {"sk", BIT(GC_SK)}, {"modifiersymbol", BIT(GC_SK)},
  {"so", BIT(GC_SO)}, {"othersymbol", BIT(GC_SO)},
  {"z", GC_Z}, {"separator", GC_Z},
  {"zs", BIT(GC_ZS)}, {"spaceseparator", BIT(GC_ZS)},
  {"zl", BIT(GC_ZL)}, {"lineseparator", BIT(GC_ZL)},
  {"zp", BIT(GC_ZP)}, {"paragraphseparator", BIT(GC_ZP)},
  {"c", GC_C}, {"other", GC_C},
  {"cc", BIT(GC_CC)}, {"control", BIT(GC_CC)},
  {"cf", BIT(GC_CF)}, {"format", BIT(GC_CF)},
  {"cs", BIT(GC_CS)}, {"surrogate", BIT(GC_CS)},
  {"co", BIT(GC_CO)}, {"privateuse", BIT(GC_CO)},
  {"cn", BIT(GC_CN)}, {"unassigned", BIT(GC_CN)},
};

#define NAME_MAX_LEN 32

/* The name without its spaces, `_` and `-`, in lower case, as Onigmo
 * compares it. False when it is longer than any name or has a NUL. */
static bool
normalize(const char *s, size_t n, char *out)
{
  size_t m = 0;
  for (size_t i = 0; i < n; i++) {
    char c = s[i];
    if (c == ' ' || c == '_' || c == '-') continue;
    if (c == '\0' || m + 1 >= NAME_MAX_LEN) return false;
    out[m++] = (c >= 'A' && c <= 'Z') ? (char)(c + 32) : c;
  }
  out[m] = '\0';
  return true;
}

static void
add_categories(uint32_t mask, regex_range_fn add, void *ctx)
{
  int i = 0;
  while (i < PROPERTY_NRUNS) {
    if (!(mask & BIT(property_runs[i] & 0xff))) { i++; continue; }
    uint32_t lo = property_runs[i] >> 8;
    /* runs of the asked categories that touch are one range */
    while (i < PROPERTY_NRUNS && (mask & BIT(property_runs[i] & 0xff))) i++;
    add(ctx, lo, i < PROPERTY_NRUNS ? (property_runs[i] >> 8) - 1 : 0x10FFFF);
  }
}

bool
property_ranges(const char *name, size_t n, regex_range_fn add, void *ctx)
{
  char key[NAME_MAX_LEN];
  if (!normalize(name, n, key)) return false;
  for (size_t i = 0; i < sizeof(categories) / sizeof(categories[0]); i++) {
    if (strcmp(key, categories[i].name) == 0) {
      add_categories(categories[i].mask, add, ctx);
      return true;
    }
  }
  if (strcmp(key, "di") == 0 || strcmp(key, "defaultignorablecodepoint") == 0) {
    for (int i = 0; i < PROPERTY_NIGNORABLE; i++) {
      add(ctx, property_ignorable[i][0], property_ignorable[i][1]);
    }
    return true;
  }
  return false;
}
