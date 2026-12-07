export function buildShuffledQueue<T extends { id: string }>(
  tracks: readonly T[],
  currentId?: string | null,
  random: () => number = Math.random
): T[] {
  const current = currentId ? tracks.find((track) => track.id === currentId) : undefined;
  const remaining = current
    ? tracks.filter((track) => track.id !== current.id)
    : [...tracks];

  for (let index = remaining.length - 1; index > 0; index -= 1) {
    const target = Math.floor(random() * (index + 1));
    [remaining[index], remaining[target]] = [remaining[target], remaining[index]];
  }

  return current ? [current, ...remaining] : remaining;
}
