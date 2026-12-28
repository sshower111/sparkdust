/// Runs on the graphics chip. It is compiled when the app opens, so building the app
/// doesn't need Xcode's separate Metal download.
let brainShaders = """
#include <metal_stdlib>
using namespace metal;

struct Shared {
    float4 view;      // width, height, reach of the brain, pixels per point
    float4 pose;      // sine and cosine of the turn, size, furthest reach
    float4 mood;      // openness, voice, breath, shimmer
    float4 arms[6];   // direction and length
    float4 sounds[12]; // the voice over the last moments, newest first
    float4 life;      // seconds since the burst, presence, sine and cosine of the tilt
};

struct Spot { float2 point; float depth; float rim; };

float soundAgo(constant Shared &s, float seconds) {
    float moment = clamp(seconds * 60.0, 0.0, 46.0);
    int i = int(moment);
    float now = s.sounds[i / 4][i % 4], next = s.sounds[(i + 1) / 4][(i + 1) % 4];
    return mix(now, next, moment - float(i));
}

Spot locate(float3 place, constant Shared &s) {
    float x = place.x * s.pose.y + place.z * s.pose.x;
    float z = place.z * s.pose.y - place.x * s.pose.x;
    float y = place.y * s.life.w + z * s.life.z;
    float front = z * s.life.w - place.y * s.life.z;

    float3 direction = float3(x, y, front) / max(length(place), 0.05);
    float push = 0.0;
    for (int i = 0; i < 6; i++) {
        float facing = max(dot(direction, s.arms[i].xyz), 0.0);
        push += s.arms[i].w * facing * facing * facing;
    }
    // Eases off near the edge of the screen instead of being cut there.
    float wanted = (s.pose.z + push) / s.pose.w;
    float radius = s.pose.w * wanted / pow(1.0 + pow(wanted, 8.0), 0.125);
    Spot spot;
    spot.point = s.view.xy * 0.5 + float2(x, y) * radius * s.view.z;
    // Strongest where the surface turns away from the viewer, which draws the outline.
    float turned = 1.0 - abs(front) / max(length(place), 0.05);
    spot.rim = turned * turned * turned * smoothstep(0.55, 0.8, length(float2(x, y * 1.35)));
    spot.depth = clamp((front + 0.75) / 1.5, 0.0, 1.0);
    return spot;
}

float4 toScreen(float2 point, constant Shared &s) {
    float2 unit = point / s.view.xy * 2.0 - 1.0;
    return float4(unit.x, -unit.y, 0.0, 1.0);
}

// White, with a hint of deep blue toward the hubs.
float3 network(float along) {
    float t = clamp(along, 0.0, 1.0);
    float3 color = mix(float3(0.08, 0.2, 0.9), float3(0.24, 0.44, 0.95), smoothstep(0.0, 0.3, t));
    return mix(color, float3(0.66, 0.74, 0.86), smoothstep(0.25, 0.75, t));
}

// What happens in the network, the sparks and the burst, is an icy blue.
constant float3 accent = float3(0.5, 0.75, 1.0);

// The tips light up with what was said a moment ago, so sounds travel outward.
float3 threadLight(float along, float shade, Spot here, constant Shared &s) {
    float sound = soundAgo(s, 0.55 * along);
    float shimmer = 0.07 * sin(along * 7.0 - s.mood.w * 1.4 + shade * 40.0);
    float light = 0.3 + 0.1 * s.mood.x + 0.26 * sound + 0.2 * s.mood.z + shimmer;
    // Hundreds of threads meet at the hubs, where full light would add up to white.
    float crowd = mix(0.22, 1.0, smoothstep(0.0, 0.4, along));
    // It forms again from the center outward.
    float formed = smoothstep(0.0, 0.5, s.life.y * 1.5 - along);
    return network(along - 0.35 * sound) * light * shade * (0.05 + 0.95 * here.depth * here.depth + 0.75 * here.rim) * crowd * formed;
}

struct Piece {
    float4 position [[position]];
    float3 light;
    float2 offset;
    float softness;
};

vertex Piece lineVertex(uint corner [[vertex_id]], uint number [[instance_id]],
                        const device float4 *data [[buffer(0)]], constant Shared &s [[buffer(1)]]) {
    float4 a = data[number * 3], b = data[number * 3 + 1];
    float shade = data[number * 3 + 2].x;
    Spot from = locate(a.xyz, s), to = locate(b.xyz, s);
    float2 way = to.point - from.point;
    float2 along = way / max(length(way), 0.001);
    float2 across = float2(-along.y, along.x);
    bool isEnd = corner >= 2;
    float side = (corner & 1) ? 1.0 : -1.0;
    Spot here = isEnd ? to : from;
    // Threads at the back are a little out of focus. The dark keeps them behind the sharp ones.
    float blur = 1.0 + 0.25 * (1.0 - here.depth);
    float width = s.view.w * 0.42 * blur;

    Piece out;
    out.position = toScreen(here.point + across * side * width, s);
    out.light = threadLight(isEnd ? b.w : a.w, shade, here, s) * 2.3 / blur;
    // The threads dissolve as the dust leaves them.
    out.light *= 1.0 - smoothstep(0.0, 0.3, s.life.x - 0.15 * a.w);
    out.offset = float2(side, 0.0);
    out.softness = 1.0;
    return out;
}

fragment float4 lineFragment(Piece in [[stage_in]]) {
    float edge = 1.0 - in.offset.x * in.offset.x;
    return float4(in.light * edge * edge, 0.0);
}

vertex Piece dotVertex(uint corner [[vertex_id]], uint number [[instance_id]],
                       const device float4 *data [[buffer(0)]], constant Shared &s [[buffer(1)]]) {
    float4 place = data[number * 2], look = data[number * 2 + 1];
    Spot here = locate(place.xyz, s);
    float2 offset = float2((corner & 1) ? 1.0 : -1.0, (corner & 2) ? 1.0 : -1.0);
    bool isDust = look.z > 1.5, isSpark = look.z > 0.5 && !isDust;

    Piece out;
    float size;
    if (isDust) {
        // The burst starts at the center and runs outward.
        float time = max(s.life.x - 0.15 * place.w, 0.0);
        float chance = look.w, other = fract(chance * 91.7 + place.x * 13.1), third = fract(chance * 47.3 + place.y * 29.7);
        float2 center = s.view.xy * 0.5;
        float2 outward = (here.point - center) / s.view.z + (float2(other, third) - 0.5) * 0.7;
        // It flies out fast, slows down like dust in air, then curls and rises a little.
        float travel = (1.0 - exp(-2.6 * time)) * (0.35 + 1.0 * chance);
        float2 curl = float2(sin(time * 2.6 + other * 6.28 + outward.y * 4.0), cos(time * 2.2 + third * 6.28 + outward.x * 4.0)) * 0.11 * time;
        here.point += (outward * travel + curl + float2(0.0, -0.1 * time * time * other)) * s.view.z;
        size = s.view.z * 0.0045 * look.y * (0.8 + 0.7 * here.depth) + 0.7;
        float fade = smoothstep(0.0, 0.12, time) * (1.0 - smoothstep(0.45, 1.6, time * (0.85 + 0.4 * third)));
        out.light = mix(network(place.w) * 1.4, accent, smoothstep(0.0, 0.3, time) * (0.35 + 0.65 * other)) * 1.25 * fade * (0.25 + 0.6 * here.depth) * look.x;
        out.softness = 1.0;
    } else if (isSpark) {
        size = s.view.z * 0.06 * look.y * (0.7 + 0.5 * here.depth);
        out.light = accent * 2.2 * (1.0 - smoothstep(0.0, 0.2, s.life.x)) * look.x * (0.45 + 0.55 * here.depth);
        out.softness = 0.0;
    } else {
        size = s.view.w * 0.62 * look.y * (0.7 + 0.8 * here.depth + 0.2 * s.mood.y) + 0.5;
        float3 light = threadLight(place.w, look.x, here, s);
        out.light = light * 1.5 * (1.0 - smoothstep(0.0, 0.3, s.life.x - 0.15 * place.w));
        out.softness = 1.0;
    }
    out.position = toScreen(here.point + offset * size, s);
    out.offset = offset;
    return out;
}

fragment float4 dotFragment(Piece in [[stage_in]]) {
    float distance = length(in.offset);
    if (distance > 1.0) discard_fragment();
    float away = 1.0 - distance;
    // A spark is a small bright core in a wide soft glow.
    float spark = 0.4 * away * away * away + 0.9 * smoothstep(0.24, 0.1, distance);
    float bead = smoothstep(0.0, 0.4, away);
    return float4(in.light * mix(spark, bead, in.softness), 0.0);
}

struct Sky { float4 position [[position]]; };

vertex Sky haloVertex(uint corner [[vertex_id]]) {
    Sky out;
    out.position = float4((corner & 1) ? 1.0 : -1.0, (corner & 2) ? 1.0 : -1.0, 0.0, 1.0);
    return out;
}

// Like the sky around the moon: lighter close to the brain, darker further away.
fragment float4 haloFragment(Sky in [[stage_in]], constant Shared &s [[buffer(1)]]) {
    float2 spot = (in.position.xy - s.view.xy * 0.5) / s.view.z;
    // Distance from the outline, which is roughly an egg lying on its side.
    float outline = length(spot / float2(0.84, 0.6));
    float away = max(outline - 1.0, 0.0);
    float glow = 0.03 * exp(-away * 4.0) + 0.042 * exp(-away * 1.4);
    // Dimmer behind the brain itself, so the threads keep their contrast.
    glow *= mix(0.6, 1.0, smoothstep(0.35, 1.05, outline));
    glow *= 0.75 + 0.25 * s.mood.x + 0.45 * s.mood.z + 0.6 * s.mood.y;
    // It flares a little at the burst and then goes dark with the dust.
    float left = s.life.y * (1.0 + 0.5 * smoothstep(0.0, 0.15, s.life.x)) * (1.0 - smoothstep(0.15, 1.4, s.life.x));
    glow *= left;
    // It thins out in every direction alike and is gone long before the drawing ends.
    glow *= 1.0 - smoothstep(0.8, 3.4, away);

    float3 color = float3(0.62, 0.7, 0.86) * glow;
    float warmth = exp(-dot(spot, spot) * 5.0) * (0.03 + 0.04 * s.mood.y + 0.02 * s.mood.z) * left;
    color += network(0.0) * warmth;
    // A little grain hides the steps between very dark shades. It is too small to show where it's fully dark.
    float grain = fract(52.9829189 * fract(dot(in.position.xy, float2(0.06711056, 0.00583715)))) - 0.5;
    grain *= 0.99;
    return float4(max(color + grain / 255.0, 0.0), 0.0);
}
"""
