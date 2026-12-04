import { NativeModule, requireNativeModule } from 'expo-modules-core';
import type {
  DownloadOptions,
  DownloadResult,
  ExtractorStatus,
  RunplayerDownloaderEvents,
  YouTubeInfo,
} from './types';

declare class RunplayerDownloaderModule extends NativeModule<RunplayerDownloaderEvents> {
  getExtractorStatus(): Promise<ExtractorStatus>;
  checkForUpdate(force: boolean): Promise<ExtractorStatus>;
  inspect(url: string): Promise<YouTubeInfo>;
  download(options: DownloadOptions): Promise<DownloadResult>;
}

export default requireNativeModule<RunplayerDownloaderModule>('RunplayerDownloader');
export * from './types';

