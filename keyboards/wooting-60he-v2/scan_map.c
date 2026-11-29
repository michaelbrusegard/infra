#include "scan_map.h"

#include "scan_select.h"

/*
 * Cells are stored as Wooting's matrix ids, (row << 5) | col, so this table
 * reads byte for byte like the split space bar table in the stock 2.13.1 and
 * 2.14.2 applications. 0xFF is an unconnected input.
 */
#define KEY(row, col) ((uint8_t)((row) << 5 | (col)))
#define NC 0xFF

static const uint8_t scan_map[SCAN_SELECT_BANKS][SCAN_SELECT_ADDRESSES] = {
    { KEY(4, 2), KEY(5, 2), KEY(1, 3), KEY(1, 2), KEY(1, 1), KEY(2, 2), KEY(2, 1), KEY(3, 2),
      KEY(3, 1), NC,        KEY(4, 0), KEY(3, 0), KEY(2, 0), KEY(1, 0), KEY(5, 0), KEY(5, 1) },
    { KEY(4, 5), KEY(5, 6), KEY(4, 6), KEY(3, 5), KEY(2, 6), KEY(2, 5), KEY(1, 7), KEY(1, 6),
      KEY(3, 4), KEY(2, 4), KEY(1, 5), KEY(1, 4), KEY(2, 3), KEY(3, 3), KEY(4, 3), KEY(4, 4) },
    { KEY(4, 9), KEY(5, 10), KEY(4, 10), KEY(2, 10), KEY(1, 10), KEY(1, 9), KEY(2, 9), KEY(3, 9),
      KEY(3, 8), KEY(2, 8), KEY(1, 8), KEY(2, 7), KEY(3, 7), KEY(3, 6), KEY(4, 7), KEY(4, 8) },
    { KEY(5, 13), KEY(5, 12), KEY(4, 13), KEY(3, 13), KEY(2, 13), KEY(1, 13), KEY(1, 12), KEY(2, 12),
      KEY(1, 11), KEY(2, 11), KEY(3, 10), KEY(5, 11), KEY(4, 11), KEY(3, 11), KEY(5, 8), KEY(5, 4) },
};

#define SPLIT_SPACE_BANK 3
#define SPLIT_SPACE_FIRST_ADDRESS 14

bool scan_map_cell(uint8_t bank, uint8_t address, bool split_space, uint8_t *row, uint8_t *col) {
    if (bank >= SCAN_SELECT_BANKS || address >= SCAN_SELECT_ADDRESSES) {
        return false;
    }
    if (!split_space && bank == SPLIT_SPACE_BANK && address >= SPLIT_SPACE_FIRST_ADDRESS) {
        return false;
    }
    uint8_t key = scan_map[bank][address];
    if (key == NC) {
        return false;
    }
    *row = key >> 5;
    *col = key & 0x1F;
    return true;
}
