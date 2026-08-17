import { delimiter, resolve } from "node:path";

const localDriverDirectory = resolve(".drivers", "msedgedriver");
process.env.PATH = `${localDriverDirectory}${delimiter}${process.env.PATH ?? ""}`;

export const config = {
  runner: "local",
  specs: ["./tests/e2e/**/*.spec.ts"],
  maxInstances: 1,
  services: [
    [
      "@wdio/tauri-service",
      {
        appBinaryPath:
          "./src-tauri/target/release/lifescale-desktop.exe",
        driverProvider: "external",
        autoDownloadEdgeDriver: true,
        autoInstallTauriDriver: true,
      },
    ],
  ],
  capabilities: [
    {
      browserName: "tauri",
      "tauri:options": {
        application: "./src-tauri/target/release/lifescale-desktop.exe",
      },
    },
  ],
  logLevel: "warn",
  waitforTimeout: 10_000,
  connectionRetryTimeout: 90_000,
  connectionRetryCount: 1,
  framework: "mocha",
  reporters: ["spec"],
  mochaOpts: {
    ui: "bdd",
    timeout: 180_000,
  },
};
