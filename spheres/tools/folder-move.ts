import { cmdMove } from "../src/move/cli";

try { process.exitCode = await cmdMove(process.argv.slice(2)); }
catch (error) { console.error(error instanceof Error ? error.message : String(error)); process.exitCode = 2; }
