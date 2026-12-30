# picoruby-usb-hid

USB HID keyboard, mouse and consumer control for PicoRuby.

## nRF52 notes

- Built on Nordic's `app_usbd` HID class, not TinyUSB.
- Keyboard, mouse and consumer control share **one** HID interface and are
  told apart by report ID 1, 2 and 3, where the RP2040 port gives each an
  interface of its own. nRF52840 has seven bulk and interrupt IN endpoints,
  and R2P2 already spends five on two CDC ACM pairs and MSC, so three more
  would not fit.
- Because they share one IN endpoint, `ready?` answers for all three: while
  a report of any type is in flight, a new one is refused and the send
  returns false rather than queueing.
- The firmware has to append the class to its own USB instance. The port
  exposes it as `picorb_usb_hid_class_inst()`.
- The firmware also has to call `picorb_usb_hid_cancel_report()` from its
  `app_usbd` event handler on `APP_USBD_EVT_DRV_RESET` and
  `APP_USBD_EVT_STOPPED`. The SDK does not report a transfer that a bus
  reset or a pulled cable cut short, and without the call every later
  report is refused until a reboot.
- The product must set `APP_USBD_HID_ENABLED` and
  `APP_USBD_HID_GENERIC_ENABLED` in its `sdk_config.h`, and set
  `APP_USBD_HID_REPORT_IDLE_TABLE_SIZE` to 4 or more: the SDK indexes that
  table by report ID on `SET_IDLE` without a bounds check. It must also
  build the SDK's HID sources. None of that can be done from a gem port.
- The interface number comes from `PICORB_USB_HID_INTERFACE`, which the
  product defines so the number does not collide with its own classes.
- IN endpoint 7 is claimed. The LED output report arrives on the control
  pipe, so no OUT endpoint is taken.
