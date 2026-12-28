# Tests of ports/rp2040 on the host, with the real BTstack (the one of
# picoruby-r2p2's pico-sdk: `rake r2p2:setup`) and a simulated controller

BTSTACK = ../../picoruby-r2p2/lib/pico-sdk/lib/btstack
BUILD   = ../../../build/picoruby-ble-test

CFLAGS = -g -fsanitize=address,undefined -DENABLE_BLE -Istub -I../include -I../ports/rp2040 \
  -I$(BTSTACK)/src -I$(BTSTACK)/platform/embedded \
  -I$(BTSTACK)/3rd-party/micro-ecc -I$(BTSTACK)/3rd-party/rijndael

SRCS = test.c $(wildcard ../ports/rp2040/*.c) $(addprefix $(BTSTACK)/, \
  $(addprefix src/, hci.c hci_cmd.c hci_dump.c hci_event.c hci_event_builder.c \
    l2cap.c l2cap_signaling.c ad_parser.c btstack_crypto.c btstack_linked_list.c \
    btstack_memory.c btstack_memory_pool.c btstack_run_loop.c btstack_run_loop_base.c \
    btstack_tlv.c btstack_tlv_none.c btstack_util.c) \
  $(addprefix src/ble/, att_db.c att_dispatch.c att_server.c gatt_client.c \
    le_device_db_tlv.c sm.c) \
  3rd-party/micro-ecc/uECC.c 3rd-party/rijndael/rijndael.c)

# The link limits of a build with other clients next to the BLE class
MULTI = -DMAX_NR_HCI_CONNECTIONS=3 -DMAX_NR_GATT_CLIENTS=2 -DPICORUBY_BTSTACK_MAX_PERIPHERAL_LINKS=2

.PHONY: all build test

all: build test

build:
	mkdir -p $(BUILD)
	$(CC) $(CFLAGS) $(SRCS) -o $(BUILD)/single
	$(CC) $(CFLAGS) $(MULTI) $(SRCS) -o $(BUILD)/multi

test: build
	$(BUILD)/single
	$(BUILD)/multi
