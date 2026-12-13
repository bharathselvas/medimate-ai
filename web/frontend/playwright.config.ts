import os from "node:os";
import path from "node:path";
import { defineConfig } from "@playwright/test";

const isWin = process.platform === "win32";
const uvicornBin = isWin ? "..\\.venv\\Scripts\\uvicorn.exe" : "../.venv/bin/uvicorn";
const e2eDb = path.join(os.tmpdir(), "medimate-e2e.db").replace(/\\/g, "/");

export default defineConfig({
  testDir: "./e2e",
  use: { channel: "chrome", baseURL: "http://localhost:5174" },
  webServer: [
    {
      command: `${uvicornBin} app.main:app --app-dir ../backend --port 8099`,
      env: {
        DATABASE_URL: `sqlite:///${e2eDb}`,
        DEMO_MODE: "false",
        CORS_ORIGINS: "http://localhost:5174",
      },
      url: "http://localhost:8099/health",
      reuseExistingServer: false,
    },
    {
      command: "npm run dev -- --host localhost",
      env: {
        VITE_API_URL: "http://localhost:8099",
      },
      url: "http://localhost:5174",
      reuseExistingServer: false,
    },
  ],
});
