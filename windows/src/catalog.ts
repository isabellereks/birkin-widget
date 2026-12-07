// Shapes of public/catalog.json, written by the Mac app's BIRKIN_EXPORT mode.

export interface Texture {
  id: string;
  name: string;
  subtitle: string;
  scan: string;
  tiling: number;
  normalIntensity: number;
  roughness: number;
  roughnessSpread: number;
  occlusion: number;
  clearCoat: number;
}

export interface Catalog {
  window: { width: number; height: number };
  camera: { fov: number; position: [number, number, number]; pitch: number };
  restYaw: number;
  environmentIntensity: number;
  styles: { id: string; name: string; family: string; screenScale: number; model: string; modelScale: [number, number, number] }[];
  leathers: { id: string; name: string; hex: string }[];
  defaultLeather: string;
  textures: Texture[];
  hardware: { id: string; name: string; color: string; roughness: number }[];
}

export interface Settings {
  style: string;
  leather: string;
  texture: string;
  hardware: string;
  alwaysOnTop: boolean;
  idleFloat: boolean;
}
