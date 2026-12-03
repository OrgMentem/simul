import { providerPlans, runProviderPhase, type LayerProgram, type PhaseRequest } from "./providers.ts";

if (process.argv[2] === "--phase") {
	const input: PhaseRequest = JSON.parse(await Bun.stdin.text());
	console.log(JSON.stringify(await runProviderPhase(input)));
} else {
	self.onmessage = async ({ data }: MessageEvent<{ programs: LayerProgram[]; from: string; to: string }>) => {
		const { programs, from, to } = data;
		self.postMessage(await providerPlans(programs, from, to));
	};
}
