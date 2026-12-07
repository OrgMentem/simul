export class Usage extends Error {}

export function takeFlag(args: string[], flag: string): boolean {
	const i = args.indexOf(flag);
	if (i < 0) return false;
	args.splice(i, 1);
	return true;
}
export function takeOpt(args: string[], flag: string): string | undefined {
	const i = args.indexOf(flag);
	if (i < 0) return undefined;
	const v = args[i + 1];
	if (v === undefined) throw new Usage(`${flag} needs a value`);
	args.splice(i, 2);
	return v;
}
export function noMore(args: string[]) {
	if (args.length) throw new Usage(`unexpected: ${args.join(" ")}`);
}
