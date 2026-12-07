#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uProgress;

out vec4 fragColor;

float hash21(vec2 p) {
  p = fract(p * vec2(123.34, 456.21));
  p += dot(p, p + 45.32);
  return fract(p.x * p.y);
}

float noise(vec2 p) {
  vec2 i = floor(p);
  vec2 f = fract(p);
  vec2 u = f * f * (3.0 - 2.0 * f);
  return mix(
    mix(hash21(i), hash21(i + vec2(1.0, 0.0)), u.x),
    mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), u.x),
    u.y
  );
}

float fbm(vec2 p) {
  float value = 0.0;
  float amp = 0.5;
  for (int i = 0; i < 4; i++) {
    value += amp * noise(p);
    p = p * 2.03 + vec2(1.7, 9.2);
    amp *= 0.5;
  }
  return value;
}

float inkField(vec2 p, float t) {
  vec2 q = vec2(fbm(p * 2.4 + vec2(0.0, t * 0.6)), fbm(p * 2.4 + vec2(5.2, 1.3)));
  vec2 warped = p + 0.38 * (q - 0.5) * smoothstep(0.0, 0.7, t);

  float dMain = length(warped - vec2(0.0, -0.05));
  float dDropA = length(warped - vec2(-0.26, 0.22)) * 1.18;
  float dDropB = length(warped - vec2(0.28, -0.24)) * 1.24;
  float dDropC = length(warped - vec2(0.22, 0.28)) * 1.32;

  float blob = min(min(dMain, dDropA), min(dDropB, dDropC));
  float radius = mix(-0.08, 1.85, pow(clamp(t, 0.0, 1.0), 0.78));
  float organic = (fbm(warped * 4.2 - t * 0.4) - 0.5) * 0.34;
  return radius - (blob + organic);
}

void main() {
  vec2 uv = FlutterFragCoord().xy / max(uSize, vec2(1.0));
  float aspect = uSize.x / max(uSize.y, 1.0);
  vec2 centered = vec2((uv.x - 0.5) * aspect, uv.y - 0.5);

  float field = inkField(centered, uProgress);
  float mask = smoothstep(-0.04, 0.06, field);

  float eps = 0.014;
  float dx = inkField(centered + vec2(eps, 0.0), uProgress) - field;
  float dy = inkField(centered + vec2(0.0, eps), uProgress) - field;
  vec3 normal = normalize(vec3(-dx * 16.0, -dy * 16.0, 1.0));
  vec3 lightDir = normalize(vec3(-0.45, -0.55, 0.70));
  float spec = pow(max(dot(normal, lightDir), 0.0), 18.0) * (1.0 - smoothstep(0.18, 0.85, uProgress));
  float crest = smoothstep(0.0, 0.05, field) * (1.0 - smoothstep(0.05, 0.16, field));

  vec3 navyTop = vec3(0.039, 0.098, 0.220);
  vec3 navyMid = vec3(0.055, 0.161, 0.369);
  vec3 seaBottom = vec3(0.078, 0.345, 0.659);
  vec3 targetCanvas = uv.y < 0.52
    ? mix(navyTop, navyMid, clamp(uv.y / 0.52, 0.0, 1.0))
    : mix(navyMid, seaBottom, clamp((uv.y - 0.52) / 0.48, 0.0, 1.0));

  vec3 inkColor = targetCanvas + vec3(0.16, 0.34, 0.55) * (spec * 0.55 + crest * 0.14);
  vec3 finalRgb = mix(vec3(1.0), clamp(inkColor, 0.0, 1.0), mask);
  fragColor = vec4(finalRgb, 1.0);
}
