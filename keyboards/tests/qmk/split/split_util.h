#pragma once

#include <stdbool.h>

/* Stands in for QMK's split_util.h, which the tests do not build; split_test.hpp fakes it. */
bool is_transport_connected(void);
