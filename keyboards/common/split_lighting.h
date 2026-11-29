#pragma once

/*
 * lighting.c on a split board, with split_lighting_config.h included from
 * the keymap's config.h. The keymap calls split_lighting_init() from
 * keyboard_post_init_user() and split_lighting_task() from
 * housekeeping_task_user(), on both halves. split_lighting_init() also
 * turns on N-key rollover, so the split boards report keys as the Wooting
 * does.
 */

void split_lighting_init(void);
void split_lighting_task(void);
