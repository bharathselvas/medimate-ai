import { defineConfig } from "@playwright/test";
export default defineConfig({
  testDir: "./e2e",
  use: { channel: "chrome", baseURL: "http://localhost:5174" },
  webServer: [
    {
      command:
        "DATABASE_URL=sqlite:////tmp/medimate-e2e.db DEMO_MODE=false CORS_ORIGINS=http://localhost:5174 ../.venv/bin/uvicorn app.main:app --app-dir ../backend --port 8099",
      url: "http://localhost:8099/health",
      reuseExistingServer: false,
    },
    {
      command:
        "VITE_API_URL=http://localhost:8099 npm run dev -- --host localhost",
      url: "http://localhost:5174",
      reuseExistingServer: false,
    },
  ],
});
