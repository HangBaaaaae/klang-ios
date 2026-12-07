#ifndef ONDA_DSP_H
#define ONDA_DSP_H

#ifdef __cplusplus
extern "C" {
#endif

void *onda_eq_create(void);
void onda_eq_destroy(void *handle);
void onda_eq_reset(void *handle);
void onda_eq_reset_filters_only(void *handle);

void onda_eq_configure(
    void *handle,
    double sample_rate,
    double preamp_db,
    const double *bands_db,
    int limiter_enabled
);

void onda_eq_configure_parametric(
    void *handle,
    double sample_rate,
    double preamp_db,
    const double *freqs,
    const double *gains_db,
    const double *qs,
    const int *kinds,
    int num_bands,
    int limiter_enabled
);

void onda_eq_set_modes(
    void *handle,
    int eq_enabled,
    int auto_loudness,
    int night_mode,
    int vocal_boost,
    int crossfeed
);

void onda_eq_set_spatial(
    void *handle,
    double stereo_width,
    double lr_balance
);

float onda_eq_get_gr(void *handle);

float onda_eq_process(
    void *handle,
    float *interleaved,
    int num_frames,
    int channels,
    double volume_lin
);

float onda_eq_process_planar(
    void *handle,
    float *left,
    float *right,
    int num_frames,
    double volume_lin
);

#ifdef __cplusplus
}
#endif

#endif /* ONDA_DSP_H */
