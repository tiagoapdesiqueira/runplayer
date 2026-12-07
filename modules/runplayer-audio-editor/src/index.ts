import { NativeModule, requireNativeModule } from 'expo-modules-core';

import type {
  RunplayerAudioEditorEvents,
  TrimResult,
  WaveformAnalysis,
} from './types';

declare class RunplayerAudioEditorModule extends NativeModule<RunplayerAudioEditorEvents> {
  analyze(uri: string, barCount: number): Promise<WaveformAnalysis>;
  startPreview(uri: string, start: number, end: number): Promise<void>;
  stopPreview(): Promise<void>;
  trim(uri: string, start: number, end: number): Promise<TrimResult>;
}

export default requireNativeModule<RunplayerAudioEditorModule>(
  'RunplayerAudioEditor'
);
export * from './types';
