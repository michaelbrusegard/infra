// QMK's lite matrix_scan() from quantum/matrix_common.c (non-split), with the
// IT8252 scanner handshake from the platform's platform.c around the read of
// the result bytes. Forte's scanner takes one snapshot per key change and holds
// it until restarted; after a restart the bytes read all up even while keys
// are down. So the bytes are read only when begin reports a pass, and
// raw_matrix keeps that snapshot until the next one. Ending a pass unmasks
// IRQ 9 by read-modify-write of an INTC enable register that the interrupt
// dispatcher also writes, so it runs with interrupts off.
#include "matrix.h"
#include "debounce.h"
#include "atomic_util.h"
#include "it8252.h"

extern matrix_row_t raw_matrix[MATRIX_ROWS];
extern matrix_row_t matrix[MATRIX_ROWS];
bool                matrix_scan_custom(matrix_row_t current_matrix[]);

uint8_t matrix_scan(void) {
    bool changed = false;
    if (it8252_kbs_pass_begin()) {
        changed = matrix_scan_custom(raw_matrix);
        ATOMIC_BLOCK_RESTORESTATE {
            it8252_kbs_pass_end();
        }
    }

    changed = debounce(raw_matrix, matrix, changed);
    matrix_scan_kb();
    return changed;
}
