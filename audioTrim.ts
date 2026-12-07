export const MIN_TRIM_DURATION = 0.5;

export type TrimRange = {
  start: number;
  end: number;
  duration: number;
};

export function normalizeTrimRange(
  start: number,
  end: number,
  sourceDuration: number
): TrimRange {
  const duration = Math.max(0, Number.isFinite(sourceDuration) ? sourceDuration : 0);
  const safeStart = Math.max(0, Math.min(Number.isFinite(start) ? start : 0, duration));
  const safeEnd = Math.max(0, Math.min(Number.isFinite(end) ? end : duration, duration));
  const normalizedEnd = Math.max(safeEnd, Math.min(duration, safeStart + MIN_TRIM_DURATION));
  const normalizedStart = Math.min(safeStart, Math.max(0, normalizedEnd - MIN_TRIM_DURATION));
  return {
    start: normalizedStart,
    end: normalizedEnd,
    duration: Math.max(0, normalizedEnd - normalizedStart),
  };
}

function replaceAndDedupe(ids: string[], oldId: string, newId: string): string[] {
  const seen = new Set<string>();
  const result: string[] = [];
  for (const id of ids) {
    const migrated = id === oldId ? newId : id;
    if (seen.has(migrated)) continue;
    seen.add(migrated);
    result.push(migrated);
  }
  return result;
}

export function migrateTrimReferences<
  TPlaylist extends { trackIds: string[] },
  TMetadata extends Record<string, any>
>(input: {
  playlists: TPlaylist[];
  recentlyPlayed: string[];
  metadataCache: Record<string, TMetadata>;
  resume: { trackId: string; position: number } | null;
  oldId: string;
  newId: string;
  trimStart: number;
  newDuration: number;
}) {
  const {
    playlists,
    recentlyPlayed,
    metadataCache,
    resume,
    oldId,
    newId,
    trimStart,
    newDuration,
  } = input;
  const nextMetadataCache = { ...metadataCache };
  const previousMetadata = metadataCache[oldId] ?? ({} as TMetadata);
  if (oldId !== newId) delete nextMetadataCache[oldId];
  nextMetadataCache[newId] = {
    ...previousMetadata,
    durationSec: newDuration,
  };

  return {
    playlists: playlists.map((playlist) => ({
      ...playlist,
      trackIds: replaceAndDedupe(playlist.trackIds, oldId, newId),
    })),
    recentlyPlayed: replaceAndDedupe(recentlyPlayed, oldId, newId),
    metadataCache: nextMetadataCache,
    resume:
      resume?.trackId === oldId
        ? {
            trackId: newId,
            position: Math.max(0, Math.min(resume.position - trimStart, newDuration)),
          }
        : resume,
  };
}

export function positionAfterTrim(
  position: number,
  trimStart: number,
  newDuration: number
): number {
  return Math.max(0, Math.min(position - trimStart, Math.max(0, newDuration - 0.25)));
}
