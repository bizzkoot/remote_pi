import { defineConfig } from "vitest/config";

export default defineConfig({
  test: {
    // Ambient remote-pi vars leak from a supervised daemon shell (how the agent
    // normally runs on this Mac). REMOTE_PI_DIRECT_CONFIG makes every test cwd
    // look like it already has a config; REMOTE_PI_DAEMON flips daemon paths.
    setupFiles: ["./vitest.setup.ts"],
  },
});
