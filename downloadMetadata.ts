export type ParsedDownloadName = {
  title: string;
  artist: string;
  albumArtist: string;
  fileBase: string;
};

export type ArtworkCandidate = {
  id: string;
  title: string;
  artist: string;
  thumbnailUrl: string;
  artworkUrl: string;
};

export function canStartDownload(
  parsed: ParsedDownloadName | null,
  url: string,
  busy: string | null,
  artworkBusy: boolean,
  selectedArtwork: string | null
): boolean {
  return !!parsed && !!url.trim() && !busy && !artworkBusy && !!selectedArtwork;
}

export function pickArtworkUrl(
  selectedArtwork: string | null,
  _artworks: Array<Pick<ArtworkCandidate, 'artworkUrl'>>
): string | undefined {
  return selectedArtwork ?? undefined;
}

const FEATURE_RE = /\s+(?:ft\.|feat\.)\s+/i;
const INVALID_FILE_CHARS = /[\\/:*?"<>|\u0000-\u001f]/g;

export function normalizeYouTubeUrl(raw: string): string {
  const value = raw.trim();
  if (!value) return '';
  try {
    const withScheme = /^https?:\/\//i.test(value) ? value : `https://${value}`;
    const url = new URL(withScheme);
    const host = url.hostname.toLowerCase().replace(/^www\./, '');

    if (host === 'youtu.be') {
      const id = url.pathname.split('/').filter(Boolean)[0];
      return id ? `https://www.youtube.com/watch?v=${id}` : value;
    }

    if (host === 'youtube.com' || host === 'm.youtube.com' || host === 'music.youtube.com') {
      const pathParts = url.pathname.split('/').filter(Boolean);
      const pathID = ['shorts', 'live', 'embed'].includes(pathParts[0])
        ? pathParts[1]
        : undefined;
      const id = url.searchParams.get('v') || pathID;
      return id ? `https://www.youtube.com/watch?v=${id}` : value;
    }
  } catch {}
  return value;
}

export function sanitizeFileBase(value: string): string {
  return value
    .replace(INVALID_FILE_CHARS, '_')
    .replace(/\s+/g, ' ')
    .replace(/[. ]+$/g, '')
    .trim()
    .slice(0, 180);
}

export function parseDownloadName(value: string): ParsedDownloadName | null {
  const clean = sanitizeFileBase(value.replace(/\.(?:mp3|m4a)$/i, ''));
  const separator = clean.indexOf(' - ');
  if (separator <= 0 || separator >= clean.length - 3) return null;

  const title = clean.slice(0, separator).trim();
  const albumArtist = clean.slice(separator + 3).trim();
  if (!title || !albumArtist) return null;
  const feature = FEATURE_RE.exec(albumArtist);
  const artist = (feature ? albumArtist.slice(0, feature.index) : albumArtist).trim();
  if (!artist) return null;

  return { title, artist, albumArtist, fileBase: `${title} - ${albumArtist}` };
}

export function suggestedDownloadName(info: {
  title?: string;
  track?: string;
  artist?: string;
  uploader?: string;
}): string {
  if (info.track && info.artist) {
    return sanitizeFileBase(`${info.track} - ${info.artist}`);
  }
  return sanitizeFileBase(info.title || '');
}

export async function searchArtwork(
  parsed: ParsedDownloadName,
  limit = 12
): Promise<ArtworkCandidate[]> {
  const term = encodeURIComponent(`${parsed.artist} ${parsed.title}`);
  const response = await fetch(
    `https://itunes.apple.com/search?term=${term}&media=music&entity=song&limit=40&country=br`
  );
  if (!response.ok) throw new Error(`Busca de capa falhou (${response.status})`);
  const payload = await response.json();
  const seen = new Set<string>();
  const results: ArtworkCandidate[] = [];

  for (const item of Array.isArray(payload?.results) ? payload.results : []) {
    const small = typeof item?.artworkUrl100 === 'string' ? item.artworkUrl100 : '';
    if (!small || seen.has(small)) continue;
    seen.add(small);
    results.push({
      id: String(item.trackId ?? small),
      title: String(item.trackName ?? ''),
      artist: String(item.artistName ?? item.collectionName ?? ''),
      thumbnailUrl: small,
      artworkUrl: small.replace(/100x100bb/g, '600x600bb'),
    });
    if (results.length >= limit) break;
  }
  return results;
}
