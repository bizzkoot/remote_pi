// Tests must start from a clean env — see vitest.config.ts.
for (const key of ["REMOTE_PI_DIRECT_CONFIG", "REMOTE_PI_DAEMON", "REMOTE_PI_RELAY", "REMOTE_PI_HOME"]) {
  delete process.env[key];
}
