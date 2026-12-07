export type ExtractorStatus = {
  installedVersion: string;
  availableVersion?: string;
  lastCheckedAt?: number;
  updated: boolean;
  restartRequired: boolean;
  message: string;
};

export type YouTubeInfo = {
  title: string;
  track?: string;
  artist?: string;
  uploader?: string;
  thumbnail?: string;
  duration?: number;
};

export type DownloadOptions = {
  url: string;
  fileBase: string;
  title: string;
  artist: string;
  albumArtist: string;
  artworkUrl?: string;
};

export type DownloadResult = {
  id: string;
  name: string;
  uri: string;
  title: string;
  artist: string;
  albumArtist: string;
  artworkUri?: string;
  artworkFileName?: string;
  duration?: number;
};

export type EmbeddedMetadata = {
  title?: string;
  artist?: string;
  artworkUri?: string;
  artworkFileName?: string;
  durationSec?: number;
};

export type RunplayerDownloaderEvents = {
  onDownloadProgress: (event: { progress: number; message: string }) => void;
};
