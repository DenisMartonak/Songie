#version 460 core

// Now Playing's background (SON-59): five cover colours in large, soft waves.
// Uniforms are set in this order by lib/ui/now_playing/wave_background.dart.

#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 uSize;
uniform float uTime;
uniform vec3 uColor0;
uniform vec3 uColor1;
uniform vec3 uColor2;
uniform vec3 uColor3;
uniform vec3 uColor4;

out vec4 fragColor;

// A soft wave crest: mostly low, never quite zero.
float wave(float x) {
  float h = 0.5 + 0.5 * sin(x);
  return 0.02 + h * h * h;
}

void main() {
  vec2 at = FlutterFragCoord().xy;
  // -1..1 along the longer side, so the waves keep their shape in any window.
  vec2 p = (at - 0.5 * uSize) / max(uSize.x, uSize.y) * 2.0;

  float t = 0.55 * uTime;

  // Bends the plane, so the bands below flow instead of running straight.
  p += 0.38 * sin(1.3 * p.yx + vec2(0.23, -0.19) * t);
  p += 0.18 * sin(2.1 * p.yx + vec2(-0.17, 0.29) * t + 1.3);

  // How strong each colour is here. The rarer it is on the cover (they come
  // most common first), the less room it gets.
  float w0 = 1.00 * wave(dot(p, vec2(1.6, 1.9)) + 0.14 * t + 0.4);
  float w1 = 0.85 * wave(dot(p, vec2(2.3, -1.2)) + 0.17 * t + 2.0);
  float w2 = 0.70 * wave(dot(p, vec2(-1.4, 2.6)) - 0.21 * t + 3.4);
  float w3 = 0.60 * wave(dot(p, vec2(2.7, 1.5)) - 0.12 * t + 4.6);
  float w4 = 0.50 * wave(dot(p, vec2(-2.2, -2.4)) + 0.19 * t + 5.8);

  // An average of the five, so nothing is brighter than the brightest.
  vec3 color = (w0 * uColor0 + w1 * uColor1 + w2 * uColor2 + w3 * uColor3 +
                w4 * uColor4) / (w0 + w1 + w2 + w3 + w4);

  // A hair of noise: wide, slow gradients show steps on 8-bit screens.
  float noise = fract(sin(dot(at, vec2(12.9898, 78.233))) * 43758.5453);
  fragColor = vec4(color + (noise - 0.5) / 255.0, 1.0);
}
