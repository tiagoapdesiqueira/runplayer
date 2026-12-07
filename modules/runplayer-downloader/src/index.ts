import { NativeModule, requireNativeModule } from 'expo-modules-core';
import type {
  DownloadOptions,
  DownloadResult,
  EmbeddedMetadata,
  ExtractorStatus,
  RunplayerDownloaderEvents,
  YouTubeInfo,
} from './types';

declare class RunplayerDownloaderModule extends NativeModule<RunplayerDownloaderEvents> {
  getExtractorStatus(): Promise<ExtractorStatus>;
  checkForUpdate(force: boolean): Promise<ExtractorStatus>;
  inspect(url: string): Promise<YouTubeInfo>;
  download(options: DownloadOptions): Promise<DownloadResult>;
  readEmbeddedMetadata(uri: string, key: string): Promise<EmbeddedMetadata>;
}

export default requireNativeModule<RunplayerDownloaderModule>('RunplayerDownloader');
export * from './types';
