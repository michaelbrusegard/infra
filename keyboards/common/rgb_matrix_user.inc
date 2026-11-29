RGB_MATRIX_EFFECT(NOISE_TRAILS)

#ifdef RGB_MATRIX_CUSTOM_EFFECT_IMPLS

#    include "lighting.h"

/* Profile 0 of the Wooting's stock 2.13.1 firmware, from lighting.c and the board's lighting_board_ hooks. */
static bool NOISE_TRAILS(effect_params_t *params) {
    return lighting_effect(params);
}

#endif
