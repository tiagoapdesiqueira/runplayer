import * as FileSystem from 'expo-file-system';

const ARTWORK_SUBDIRECTORY = '.runplayer/artwork/';

export type ArtworkMetadata = {
  artworkUri?: string;
  artworkFileName?: string;
  [key: string]: unknown;
};

export function artworkFileNameFromUri(uri?: string): string | undefined {
  if (!uri) return undefined;
  const raw = uri.split(/[?#]/, 1)[0].split('/').pop();
  if (!raw) return undefined;
  try {
    const decoded = decodeURIComponent(raw);
    if (!decoded || decoded === '.' || decoded === '..' || /[\\/]/.test(decoded)) return undefined;
    return decoded;
  } catch {
    return undefined;
  }
}

export function artworkUriFromFileName(
  fileName: string,
  documentDirectory = FileSystem.documentDirectory ?? ''
): string {
  const base = documentDirectory.endsWith('/') ? documentDirectory : `${documentDirectory}/`;
  return `${base}${ARTWORK_SUBDIRECTORY}${encodeURIComponent(fileName)}`;
}

export async function repairArtworkReference<T extends ArtworkMetadata>(
  metadata: T
): Promise<{ metadata: T; changed: boolean; needsEmbeddedRefresh: boolean }> {
  const originalUri = metadata.artworkUri;
  const fileName = metadata.artworkFileName ?? artworkFileNameFromUri(originalUri);

  if (originalUri) {
    try {
      if ((await FileSystem.getInfoAsync(originalUri)).exists) {
        const shouldAddFileName = !!fileName && metadata.artworkFileName !== fileName;
        const normalized = shouldAddFileName
          ? { ...metadata, artworkFileName: fileName }
          : metadata;
        return {
          metadata: normalized as T,
          changed: shouldAddFileName,
          needsEmbeddedRefresh: false,
        };
      }
    } catch {}
  }

  if (fileName) {
    const relocatedUri = artworkUriFromFileName(fileName);
    try {
      if ((await FileSystem.getInfoAsync(relocatedUri)).exists) {
        return {
          metadata: { ...metadata, artworkUri: relocatedUri, artworkFileName: fileName } as T,
          changed: relocatedUri !== originalUri || metadata.artworkFileName !== fileName,
          needsEmbeddedRefresh: false,
        };
      }
    } catch {}
  }

  const { artworkUri: _artworkUri, artworkFileName: _artworkFileName, ...rest } = metadata;
  return {
    metadata: rest as T,
    changed: !!originalUri || !!metadata.artworkFileName,
    needsEmbeddedRefresh: !!originalUri || !!metadata.artworkFileName,
  };
}
