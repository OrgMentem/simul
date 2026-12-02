// Brief 4B2b, case (c) (dev/agent-areas/design-history.md "When the extension did not load"): a factory that throws before it registers
// anything. Not part of the install. A probe links it into a lab as `agent-areas.ts`.
export default function failFactory(): void {
	throw new Error("agent-areas 4b2b probe: the factory throws before it registers anything");
}
