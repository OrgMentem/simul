import { afterAll } from "bun:test";
import { removeScratch } from "./scratch.ts";

// Only a preload's hook covers every test file: one in an imported module attaches to the first file that imports it.
afterAll(removeScratch);
