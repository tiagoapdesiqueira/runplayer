import RunplayerDownloader, {
  DownloadOptions,
  DownloadResult,
  ExtractorStatus,
  YouTubeInfo,
} from 'runplayer-downloader';

export type { DownloadOptions, DownloadResult, ExtractorStatus, YouTubeInfo };

export const YouTubeDownloader = {
  getExtractorStatus: (): Promise<ExtractorStatus> =>
    RunplayerDownloader.getExtractorStatus(),
  checkForUpdate: (force = false): Promise<ExtractorStatus> =>
    RunplayerDownloader.checkForUpdate(force),
  inspect: (url: string): Promise<YouTubeInfo> => RunplayerDownloader.inspect(url),
  download: (options: DownloadOptions): Promise<DownloadResult> =>
    RunplayerDownloader.download(options),
  addProgressListener: (listener: (event: { progress: number; message: string }) => void) =>
    RunplayerDownloader.addListener('onDownloadProgress', listener),
};

