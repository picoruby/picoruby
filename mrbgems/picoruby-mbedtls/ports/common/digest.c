#include "digest.h"
#include "mbedtls/md.h"
#include "mbedtls/sha1.h"
#include "mbedtls/sha256.h"
#include <string.h>

int
MbedTLS_digest_algorithm_name(const char * name)
{
  int ret;
  if (strcmp(name, "sha256") == 0) {
    ret = (int)MBEDTLS_MD_SHA256;
  } else if (strcmp(name, "sha1") == 0) {
    ret = (int)MBEDTLS_MD_SHA1;
  } else if (strcmp(name, "md5") == 0) {
    ret = (int)MBEDTLS_MD_MD5;
  } else if (strcmp(name, "sha384") == 0) {
    ret = (int)MBEDTLS_MD_SHA384;
  } else if (strcmp(name, "sha512") == 0) {
    ret = (int)MBEDTLS_MD_SHA512;
  } else if (strcmp(name, "none") == 0) {
    ret = (int)MBEDTLS_MD_NONE;
  } else {
    ret = -1;
  }
  return ret;
}

int
MbedTLS_digest_instance_size(void)
{
  return sizeof(mbedtls_md_context_t);
}

int
MbedTLS_digest_new(unsigned char *data, int alg)
{
  mbedtls_md_context_t *ctx = (mbedtls_md_context_t *)data;
  mbedtls_md_init(ctx);

  const mbedtls_md_info_t *md_info = mbedtls_md_info_from_type((mbedtls_md_type_t)alg);
  int ret;
  ret = mbedtls_md_setup(ctx, md_info, 0);
  if (ret != 0) {
    mbedtls_md_free(ctx);
    return DIGEST_FAILED_TO_SETUP;
  }
  ret = mbedtls_md_starts(ctx);
  if (ret != 0) {
    mbedtls_md_free(ctx);
    return DIGEST_FAILED_TO_START;
  }
  return DIGEST_SUCCESS;
}

/* dst (not set up) takes the algorithm and the state of src: the input
 * so far, so that both go on from there on their own */
int
MbedTLS_digest_clone(unsigned char *dst_data, unsigned char *src_data)
{
  mbedtls_md_context_t *dst = (mbedtls_md_context_t *)dst_data;
  mbedtls_md_context_t *src = (mbedtls_md_context_t *)src_data;
  mbedtls_md_init(dst);
  if (mbedtls_md_setup(dst, mbedtls_md_info_from_ctx(src), 0) != 0) {
    mbedtls_md_free(dst);
    return DIGEST_FAILED_TO_SETUP;
  }
  if (mbedtls_md_clone(dst, src) != 0) {
    mbedtls_md_free(dst);
    return DIGEST_FAILED_TO_SETUP;
  }
  return DIGEST_SUCCESS;
}

int
MbedTLS_digest_update(unsigned char *data, const unsigned char *input, size_t ilen)
{
  mbedtls_md_context_t *ctx = (mbedtls_md_context_t *)data;
  return mbedtls_md_update(ctx, input, ilen);
}

size_t
MbedTLS_digest_get_size(unsigned char *data)
{
  mbedtls_md_context_t *ctx = (mbedtls_md_context_t *)data;
  const mbedtls_md_info_t *md_info = mbedtls_md_info_from_ctx(ctx);
  return mbedtls_md_get_size(md_info);
}

int
MbedTLS_digest_finish(unsigned char *data, unsigned char *output)
{
  mbedtls_md_context_t *ctx = (mbedtls_md_context_t *)data;
  return mbedtls_md_finish(ctx, output);
}

void
MbedTLS_digest_free(unsigned char *data)
{
  mbedtls_md_context_t *ctx = (mbedtls_md_context_t *)data;
  if (ctx != NULL) {
    mbedtls_md_free(ctx);
  }
}
