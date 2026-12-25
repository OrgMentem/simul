import { afterAll } from "bun:test";
import { removeScratch, sweepScratch } from "./scratch.ts";

sweepScratch();

// Only a preload's hook covers every test file: one in an imported module attaches to the first file that imports it.
afterAll(removeScratch);
