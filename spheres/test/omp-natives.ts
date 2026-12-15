import * as os from "node:os";
import { installedOmp, ompNativesDir } from "../src/kit/omp-host";

// A fixture home has no unpacked omp addon. Fixtures copy process.env, so
// this points the omp that hosts Kit's checks at the user's copy.
const omp = installedOmp(os.homedir());
const dir = omp && ompNativesDir(omp.version);
if (dir) process.env.PI_NATIVES_DIR = dir;
