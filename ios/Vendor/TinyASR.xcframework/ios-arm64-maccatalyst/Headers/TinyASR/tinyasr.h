/* The part of tinyasr's C API that Rolyn calls. tinyasr is Apache 2.0, https://github.com/dkaraush/tinyasr.
 * Changed for Rolyn: no speech-detector model file is needed, see own-speech-detector.patch.
 * Audio is mono float, 16 kHz, -1...1. Returned strings belong to the object and stay valid until its next call. */
#ifndef TINYASR_H
#define TINYASR_H
#include <stddef.h>
#include <stdint.h>

typedef struct tinyasr_models tinyasr_models;
typedef struct tinyasr_file tinyasr_file;

/* NULL on failure, with the reason in err. */
tinyasr_models *tinyasr_load_file(const char *asr_path, char *err, size_t err_len);
void tinyasr_free(tinyasr_models *m);

/* One recording in one language. beam 0 is the default width. NULL on failure, with the reason in err. */
tinyasr_file *tinyasr_file_new(const tinyasr_models *m, const char *lang, uint32_t beam, char *err, size_t err_len);
/* Words to expect; any may be NULL. score <= 0 uses the default. */
void tinyasr_file_set_context(tinyasr_file *f, const char *title, const char *description, const char *caption,
                              float score);
void tinyasr_file_push(tinyasr_file *f, const float *pcm, size_t n);
void tinyasr_file_finish(tinyasr_file *f);
/* A JSON array of {"text","start","end"}, or NULL when there is no more. */
const char *tinyasr_file_next(tinyasr_file *f);
void tinyasr_file_free(tinyasr_file *f);

#endif
