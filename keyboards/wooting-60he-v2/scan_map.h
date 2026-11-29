#pragma once

#include <stdbool.h>
#include <stdint.h>

/*
 * Which key cell each analog input of the Wooting 60HE v2 reads, as wired on
 * the PCB. An input is a (bank, address) pair as selected through
 * scan_select.h; a cell is a (row, col) of Wooting's 6x14 matrix, the same
 * cells keymap.c is laid out on.
 *
 * The ANSI PCB has 61 switches. The split space bar PCB adds two, at cells
 * (5,8) and (5,4), on bank 3 addresses 14 and 15, which the ANSI PCB leaves
 * unconnected. Pass split_space for the PCB the firmware runs on.
 *
 * Returns false for an unconnected input or one out of range, and leaves row
 * and col untouched.
 */
bool scan_map_cell(uint8_t bank, uint8_t address, bool split_space, uint8_t *row, uint8_t *col);
