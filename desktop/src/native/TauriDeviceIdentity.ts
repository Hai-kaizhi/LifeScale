import { callNative } from "./nativeBridge";

let cachedDeviceId: Promise<string | undefined> | undefined;

/** Returns the stable installation ID already owned by the Tauri vault state. */
export function getInstallDeviceId(): Promise<string | undefined> {
  cachedDeviceId ??= callNative<string>("get_install_device_id").then((result) =>
    result.ok && result.value.trim().length > 0 ? result.value.trim() : undefined,
  );
  return cachedDeviceId;
}
