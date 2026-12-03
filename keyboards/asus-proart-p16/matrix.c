// CUSTOM_MATRIX = lite reader for the IT8252 keyboard scan buffer on Forte.
//
// The stock firmware (FGA00000.H7606WW.001) runs the controller's hardware
// keyboard auto-scan and reads its result as 16 active-low bytes, one per
// strobe (KSO), at 0xF01D10 + strobe; bit n of a byte is sense input (KSI) n.
// This file only reads that buffer. It does not configure the auto-scan, so
// whatever brings the board up must have started it before matrix_init().
//
// QMK layout: 8 rows = sense inputs, 16 columns = strobes.

#include "matrix.h"

_Static_assert(MATRIX_ROWS == 8, "rows are the 8 KSI sense inputs");
_Static_assert(MATRIX_COLS == 16, "columns are the 16 KSO strobes");

#define SCAN_BANK ((volatile const uint8_t *)0x00F01D10u)

void matrix_init_custom(void) {}

bool matrix_scan_custom(matrix_row_t current_matrix[]) {
    matrix_row_t rows[MATRIX_ROWS] = {0};

    for (uint8_t col = 0; col < MATRIX_COLS; col++) {
        uint8_t pressed = (uint8_t)~SCAN_BANK[col];
        for (uint8_t row = 0; row < MATRIX_ROWS; row++) {
            if (pressed & (1u << row)) {
                rows[row] |= MATRIX_ROW_SHIFTER << col;
            }
        }
    }

    bool changed = false;
    for (uint8_t row = 0; row < MATRIX_ROWS; row++) {
        if (current_matrix[row] != rows[row]) {
            current_matrix[row] = rows[row];
            changed             = true;
        }
    }
    return changed;
}
