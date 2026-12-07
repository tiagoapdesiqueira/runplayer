import React, { useEffect, useMemo, useRef, useState } from 'react';
import {
  ActivityIndicator,
  Alert,
  Modal,
  PanResponder,
  Pressable,
  SafeAreaView,
  StyleSheet,
  Text,
  View,
} from 'react-native';
import { Ionicons } from '@expo/vector-icons';
import RunplayerAudioEditor, {
  PreviewProgressEvent,
} from 'runplayer-audio-editor';

import { MIN_TRIM_DURATION } from './audioTrim';
import { ff, font, radius, spacing, theme, weight } from './theme';

export type AudioTrimTarget = {
  id: string;
  uri: string;
  title: string;
  artist?: string;
};

type Props = {
  target: AudioTrimTarget | null;
  onCancel: () => void;
  onSave: (start: number, end: number) => Promise<void>;
};

function formatTime(value: number, precise = false): string {
  const safe = Math.max(0, Number.isFinite(value) ? value : 0);
  const minutes = Math.floor(safe / 60);
  const seconds = safe - minutes * 60;
  return precise
    ? `${minutes}:${seconds.toFixed(1).padStart(4, '0')}`
    : `${minutes}:${Math.floor(seconds).toString().padStart(2, '0')}`;
}

export default function AudioTrimEditor({ target, onCancel, onSave }: Props) {
  const [peaks, setPeaks] = useState<number[]>([]);
  const [duration, setDuration] = useState(0);
  const [start, setStart] = useState(0);
  const [end, setEnd] = useState(0);
  const [waveWidth, setWaveWidth] = useState(1);
  const [loading, setLoading] = useState(false);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState('');
  const [previewPosition, setPreviewPosition] = useState(0);
  const [previewPlaying, setPreviewPlaying] = useState(false);

  const startRef = useRef(0);
  const endRef = useRef(0);
  const durationRef = useRef(0);
  const widthRef = useRef(1);
  const dragOriginRef = useRef(0);
  const targetRef = useRef<AudioTrimTarget | null>(target);
  targetRef.current = target;

  const playPreviewRange = async (previewStart: number, previewEnd: number) => {
    const currentTarget = targetRef.current;
    if (!currentTarget) return;
    try {
      setError('');
      setPreviewPosition(previewStart);
      await RunplayerAudioEditor.startPreview(
        currentTarget.uri,
        previewStart,
        previewEnd
      );
    } catch (reason: any) {
      setError(reason?.message || 'Não foi possível reproduzir a seleção.');
    }
  };

  const previewFromStart = () => {
    void playPreviewRange(startRef.current, endRef.current);
  };

  const previewBeforeEnd = () => {
    void playPreviewRange(
      Math.max(startRef.current, endRef.current - 10),
      endRef.current
    );
  };

  const stopPreviewForAdjustment = () => {
    setPreviewPlaying(false);
    RunplayerAudioEditor.stopPreview().catch(() => {});
  };

  const updateStart = (value: number) => {
    const next = Math.max(
      0,
      Math.min(value, Math.max(0, endRef.current - MIN_TRIM_DURATION))
    );
    startRef.current = next;
    setStart(next);
  };

  const updateEnd = (value: number) => {
    const next = Math.min(
      durationRef.current,
      Math.max(value, startRef.current + MIN_TRIM_DURATION)
    );
    endRef.current = next;
    setEnd(next);
  };

  const startPan = useMemo(
    () =>
      PanResponder.create({
        onStartShouldSetPanResponder: () => true,
        onMoveShouldSetPanResponder: () => true,
        onPanResponderGrant: () => {
          stopPreviewForAdjustment();
          dragOriginRef.current = startRef.current;
        },
        onPanResponderMove: (_, gesture) => {
          const delta = (gesture.dx / Math.max(1, widthRef.current)) * durationRef.current;
          updateStart(dragOriginRef.current + delta);
        },
        onPanResponderRelease: previewFromStart,
      }),
    []
  );

  const endPan = useMemo(
    () =>
      PanResponder.create({
        onStartShouldSetPanResponder: () => true,
        onMoveShouldSetPanResponder: () => true,
        onPanResponderGrant: () => {
          stopPreviewForAdjustment();
          dragOriginRef.current = endRef.current;
        },
        onPanResponderMove: (_, gesture) => {
          const delta = (gesture.dx / Math.max(1, widthRef.current)) * durationRef.current;
          updateEnd(dragOriginRef.current + delta);
        },
        onPanResponderRelease: previewBeforeEnd,
      }),
    []
  );

  useEffect(() => {
    const sub = RunplayerAudioEditor.addListener(
      'onPreviewProgress',
      (event: PreviewProgressEvent) => {
        setPreviewPosition(event.position);
        setPreviewPlaying(event.isPlaying);
      }
    );
    return () => sub.remove();
  }, []);

  useEffect(() => {
    if (!target) return;
    let active = true;
    setLoading(true);
    setError('');
    setPeaks([]);
    setPreviewPlaying(false);
    setPreviewPosition(0);
    RunplayerAudioEditor.analyze(target.uri, 120)
      .then((analysis) => {
        if (!active) return;
        setPeaks(analysis.peaks);
        setDuration(analysis.duration);
        durationRef.current = analysis.duration;
        startRef.current = 0;
        endRef.current = analysis.duration;
        setStart(0);
        setEnd(analysis.duration);
      })
      .catch((reason) => {
        if (active) setError(reason?.message || 'Não foi possível analisar a música.');
      })
      .finally(() => {
        if (active) setLoading(false);
      });
    return () => {
      active = false;
      RunplayerAudioEditor.stopPreview().catch(() => {});
    };
  }, [target?.id, target?.uri]);

  const togglePreview = async () => {
    if (!target || loading || saving) return;
    try {
      if (previewPlaying) {
        await RunplayerAudioEditor.stopPreview();
      } else {
        await playPreviewRange(start, end);
      }
    } catch (reason: any) {
      setError(reason?.message || 'Não foi possível reproduzir a seleção.');
    }
  };

  const confirmSave = () => {
    if (!target || saving || end - start < MIN_TRIM_DURATION) return;
    Alert.alert(
      'Substituir o arquivo original?',
      'O trecho fora da seleção será removido permanentemente. Se precisar, você poderá baixar a música novamente.',
      [
        { text: 'Cancelar', style: 'cancel' },
        {
          text: 'Salvar recorte',
          style: 'destructive',
          onPress: async () => {
            setSaving(true);
            setError('');
            try {
              await RunplayerAudioEditor.stopPreview();
              await onSave(start, end);
            } catch (reason: any) {
              setError(reason?.message || 'Não foi possível salvar o recorte.');
            } finally {
              setSaving(false);
            }
          },
        },
      ]
    );
  };

  const reset = () => {
    RunplayerAudioEditor.stopPreview().catch(() => {});
    startRef.current = 0;
    endRef.current = duration;
    setStart(0);
    setEnd(duration);
    setPreviewPosition(0);
  };

  const selectedDuration = Math.max(0, end - start);
  const previewRatio = duration > 0 ? previewPosition / duration : 0;

  return (
    <Modal visible={!!target} animationType="slide" onRequestClose={onCancel}>
      <SafeAreaView style={styles.container}>
        <View style={styles.header}>
          <Pressable onPress={onCancel} disabled={saving} hitSlop={10}>
            <Text style={styles.headerAction}>Cancelar</Text>
          </Pressable>
          <Text style={styles.headerTitle}>Recortar áudio</Text>
          <Pressable onPress={confirmSave} disabled={saving || loading} hitSlop={10}>
            <Text style={[styles.headerAction, styles.saveAction]}>Salvar</Text>
          </Pressable>
        </View>

        <View style={styles.content}>
          <Text numberOfLines={1} style={styles.title}>{target?.title}</Text>
          {target?.artist ? <Text numberOfLines={1} style={styles.artist}>{target.artist}</Text> : null}

          <View
            style={styles.waveform}
            onLayout={(event) => {
              const width = Math.max(1, event.nativeEvent.layout.width);
              widthRef.current = width;
              setWaveWidth(width);
            }}
          >
            {loading ? (
              <View style={styles.waveCenter}>
                <ActivityIndicator color={theme.accent} />
                <Text style={styles.helper}>Analisando forma de onda…</Text>
              </View>
            ) : peaks.length > 0 ? (
              <View style={styles.bars}>
                {peaks.map((peak, index) => {
                  const time = ((index + 0.5) / peaks.length) * duration;
                  const selected = time >= start && time <= end;
                  return (
                    <View
                      key={index}
                      style={[
                        styles.bar,
                        {
                          height: Math.max(3, peak * 132),
                          backgroundColor: selected ? theme.accent : theme.textDim,
                        },
                      ]}
                    />
                  );
                })}
              </View>
            ) : (
              <View style={styles.waveCenter}>
                <Text style={styles.helper}>{error || 'Forma de onda indisponível'}</Text>
              </View>
            )}

            {!loading && duration > 0 ? (
              <>
                <View
                  {...startPan.panHandlers}
                  style={[styles.handle, { left: (start / duration) * waveWidth - 12 }]}
                >
                  <View style={styles.handleCap} />
                  <View style={styles.handleLine} />
                </View>
                <View
                  {...endPan.panHandlers}
                  style={[styles.handle, { left: (end / duration) * waveWidth - 12 }]}
                >
                  <View style={[styles.handleCap, styles.endCap]} />
                  <View style={styles.handleLine} />
                </View>
                {previewPlaying ? (
                  <View style={[styles.playhead, { left: previewRatio * waveWidth }]} />
                ) : null}
              </>
            ) : null}
          </View>

          <View style={styles.selectionSummary}>
            <Text style={styles.timeStrong}>{formatTime(start, true)}</Text>
            <Text style={styles.selectionDuration}>Selecionado: {formatTime(selectedDuration)}</Text>
            <Text style={styles.timeStrong}>{formatTime(end, true)}</Text>
          </View>

          <AdjustmentRow
            label="Início"
            value={start}
            onAdjust={(delta) => {
              updateStart(startRef.current + delta);
              previewFromStart();
            }}
          />
          <AdjustmentRow
            label="Fim"
            value={end}
            onAdjust={(delta) => {
              updateEnd(endRef.current + delta);
              previewBeforeEnd();
            }}
          />

          {error ? <Text style={styles.error}>{error}</Text> : null}

          <View style={styles.actions}>
            <Pressable onPress={togglePreview} disabled={loading || saving} style={styles.previewButton}>
              <Ionicons
                name={previewPlaying ? 'pause' : 'play'}
                size={18}
                color={theme.text}
              />
              <Text style={styles.previewText}>
                {previewPlaying ? 'Pausar prévia' : 'Reproduzir seleção'}
              </Text>
            </Pressable>
            <Pressable onPress={reset} disabled={loading || saving} style={styles.resetButton}>
              <Text style={styles.resetText}>Redefinir</Text>
            </Pressable>
          </View>
        </View>

        {saving ? (
          <View style={styles.savingOverlay}>
            <ActivityIndicator color={theme.accent} />
            <Text style={styles.savingText}>Salvando e validando o recorte…</Text>
          </View>
        ) : null}
      </SafeAreaView>
    </Modal>
  );
}

function AdjustmentRow({
  label,
  value,
  onAdjust,
}: {
  label: string;
  value: number;
  onAdjust: (delta: number) => void;
}) {
  return (
    <View style={styles.adjustRow}>
      <View style={styles.adjustLabelWrap}>
        <Text style={styles.adjustLabel}>{label}</Text>
        <Text style={styles.adjustValue}>{formatTime(value, true)}</Text>
      </View>
      {[-1, -0.1, 0.1, 1].map((delta) => (
        <Pressable key={delta} onPress={() => onAdjust(delta)} style={styles.adjustButton}>
          <Text style={styles.adjustButtonText}>{delta > 0 ? '+' : ''}{delta}s</Text>
        </Pressable>
      ))}
    </View>
  );
}

const styles = StyleSheet.create({
  container: { flex: 1, backgroundColor: theme.bg },
  header: {
    height: 52,
    paddingHorizontal: spacing.lg,
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    borderBottomWidth: 1,
    borderBottomColor: theme.divider,
  },
  headerTitle: { color: theme.text, fontFamily: ff, fontSize: font.callout, fontWeight: weight.semibold },
  headerAction: { color: theme.textSoft, fontFamily: ff, fontSize: font.button },
  saveAction: { color: theme.accent, fontWeight: weight.semibold },
  content: { flex: 1, paddingHorizontal: spacing.lg, paddingTop: spacing.xxl },
  title: { color: theme.text, fontFamily: ff, fontSize: font.title3, fontWeight: weight.semibold, textAlign: 'center' },
  artist: { color: theme.textMuted, fontFamily: ff, fontSize: font.small, textAlign: 'center', marginTop: spacing.xs },
  waveform: {
    height: 174,
    marginTop: spacing.xxxl,
    borderRadius: radius.lg,
    backgroundColor: theme.surface,
    overflow: 'hidden',
    justifyContent: 'center',
  },
  bars: { height: 144, flexDirection: 'row', alignItems: 'center', gap: 1, paddingHorizontal: 2 },
  bar: { flex: 1, minWidth: 1, borderRadius: 1 },
  waveCenter: { alignItems: 'center', gap: spacing.sm },
  helper: { color: theme.textMuted, fontFamily: ff, fontSize: font.small },
  handle: { position: 'absolute', top: 0, bottom: 0, width: 24, alignItems: 'center' },
  handleLine: { width: 2, flex: 1, backgroundColor: theme.text },
  handleCap: { width: 20, height: 22, borderBottomRightRadius: 8, backgroundColor: theme.text },
  endCap: { borderBottomRightRadius: 0, borderBottomLeftRadius: 8 },
  playhead: { position: 'absolute', top: 0, bottom: 0, width: 1, backgroundColor: '#ffffffaa' },
  selectionSummary: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', marginTop: spacing.md },
  timeStrong: { color: theme.text, fontFamily: ff, fontSize: font.small, fontWeight: weight.semibold },
  selectionDuration: { color: theme.textMuted, fontFamily: ff, fontSize: font.small },
  adjustRow: { flexDirection: 'row', alignItems: 'center', gap: spacing.sm, marginTop: spacing.xl },
  adjustLabelWrap: { width: 72 },
  adjustLabel: { color: theme.textSoft, fontFamily: ff, fontSize: font.small },
  adjustValue: { color: theme.text, fontFamily: ff, fontSize: font.small, fontWeight: weight.semibold, marginTop: 2 },
  adjustButton: { flex: 1, height: 38, borderRadius: radius.md, backgroundColor: theme.surfaceHigh, alignItems: 'center', justifyContent: 'center' },
  adjustButtonText: { color: theme.textSoft, fontFamily: ff, fontSize: font.caption, fontWeight: weight.semibold },
  error: { color: '#ff8a80', fontFamily: ff, fontSize: font.small, textAlign: 'center', marginTop: spacing.lg },
  actions: { flexDirection: 'row', gap: spacing.md, marginTop: spacing.xxxl },
  previewButton: { flex: 1, height: 48, borderRadius: radius.full, backgroundColor: theme.surfaceHigh, flexDirection: 'row', alignItems: 'center', justifyContent: 'center', gap: spacing.sm },
  previewText: { color: theme.text, fontFamily: ff, fontSize: font.button, fontWeight: weight.semibold },
  resetButton: { width: 108, height: 48, borderRadius: radius.full, borderWidth: 1, borderColor: theme.dividerStrong, alignItems: 'center', justifyContent: 'center' },
  resetText: { color: theme.textSoft, fontFamily: ff, fontSize: font.button },
  savingOverlay: { ...StyleSheet.absoluteFillObject, backgroundColor: 'rgba(11,11,14,0.86)', alignItems: 'center', justifyContent: 'center', gap: spacing.md },
  savingText: { color: theme.textSoft, fontFamily: ff, fontSize: font.body },
});
