#pragma once

#include <stdbool.h>
#include <stdint.h>

/*
 * Stands in for QMK's split transactions, which the tests do not build: the
 * IDs the keymap's config.h asks for, and the RPC calls split_test.hpp fakes.
 */
enum { SPLIT_TRANSACTION_IDS_USER };

/* The most an RPC carries each way, as QMK's transport.h sets it. */
#define RPC_M2S_BUFFER_SIZE 32
#define RPC_S2M_BUFFER_SIZE 32

typedef void (*slave_callback_t)(uint8_t initiator2target_buffer_size, const void *initiator2target_buffer, uint8_t target2initiator_buffer_size, void *target2initiator_buffer);

void transaction_register_rpc(int8_t transaction_id, slave_callback_t callback);
bool transaction_rpc_exec(int8_t transaction_id, uint8_t initiator2target_buffer_size, const void *initiator2target_buffer, uint8_t target2initiator_buffer_size, void *target2initiator_buffer);
