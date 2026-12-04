declare module 'react-native-reanimated' {
  import type { ComponentType } from 'react';

  type SharedValue<T> = { value: T };

  const Animated: ComponentType<any> & {
    View: ComponentType<any>;
    Text: ComponentType<any>;
    Image: ComponentType<any>;
    ScrollView: ComponentType<any>;
  };

  export default Animated;
  export function runOnJS<T extends (...args: any[]) => any>(fn: T): T;
  export function useSharedValue<T>(value: T): SharedValue<T>;
  export function useAnimatedStyle<T extends object>(factory: () => T): T;
}

