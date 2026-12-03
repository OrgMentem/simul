// A named omp profile takes precedence over the explicit PI_CODING_AGENT_DIR.
// The probe's shell launcher also uses this pattern on the terminal's environment.
export const SCRATCH_ENV_VAR = /^(PI_[A-Za-z0-9_]*|OMP_PROFILE|OMPCODE|SIMUL_SPHERES_[A-Za-z0-9_]*|SIMUL_SPHERES)$/;

/** The caller's environment without its omp session, profile, or spheres settings. */
export function scratchEnv(agent: string): Record<string, string> {
	const env: Record<string, string> = {};
	for (const [k, v] of Object.entries(process.env)) {
		if (v !== undefined && !SCRATCH_ENV_VAR.test(k)) env[k] = v;
	}
	env.PI_CODING_AGENT_DIR = agent;
	return env;
}
