export type RunplayerAudioTrack = {
  id: string;
  url: string;
  title?: string;
  artist?: string;
  artworkUri?: string;
};

export type PositionEvent = {
  position: number;
  duration: number;
};

export type StateEvent = {
  isPlaying: boolean;
};

export type TrackChangeEvent = {
  index: number;
  trackId: string;
  isCrossfade?: boolean;
};

export type RemoteEvent = Record<string, never>;

export type RemoteCommandDiagnostic = {
  sequence: number;
  command: string;
  wasPlaying: boolean;
  isPlaying: boolean;
  nodeIsPlaying: boolean;
  engineIsRunning: boolean;
  nowPlayingRate: number;
};

export type RunplayerAudioEvents = {
  onPositionChanged: (event: PositionEvent) => void;
  onStateChanged: (event: StateEvent) => void;
  onTrackChanged: (event: TrackChangeEvent) => void;
  onRemotePlay: (event: RemoteEvent) => void;
  onRemotePause: (event: RemoteEvent) => void;
  onRemoteNext: (event: RemoteEvent) => void;
  onRemotePrev: (event: RemoteEvent) => void;
};
