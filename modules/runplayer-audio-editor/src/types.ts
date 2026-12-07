export type WaveformAnalysis = {
  duration: number;
  peaks: number[];
};

export type PreviewProgressEvent = {
  position: number;
  isPlaying: boolean;
};

export type TrimResult = {
  oldId: string;
  newId: string;
  uri: string;
  duration: number;
};

export type RunplayerAudioEditorEvents = {
  onPreviewProgress: (event: PreviewProgressEvent) => void;
};
