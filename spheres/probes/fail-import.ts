// Brief 4B2b, case (b) (dev/spheres/design-history.md "When the extension did not load"): a module that fails at import, as after an
// omp update that moved an internal module. Not part of the install. A probe links it into a lab as
// `simul-spheres.ts`. The first import names an omp module path that does not exist; the second is the real
// extension by a relative path, so both are in the source graph whose `@oh-my-pi/*` imports omp rewrites.
// @ts-expect-error: the module does not exist, on purpose.
import "@oh-my-pi/pi-coding-agent/config/simul-spheres-4b2b-moved";
export { default } from "../extension/simul-spheres.ts";
