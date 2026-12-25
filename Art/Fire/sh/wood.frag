#version 300 es
//#common
//#pile
// Where burning gas leaves the wood and the coals, for each of the three sheets of flame. It leaves the very spots
// that room.frag shows black and glowing, and nowhere else.
in vec2 uv;
out vec4 color;


void main() {
    vec2 m = BOX_AT + uv * BOX;
    vec2 s = ((m - SEEN_AT) / SEEN) * 2.0 - 1.0;
    vec3 fwd = normalize(AIM - EYE), right = vec3(1, 0, 0), up = cross(right, fwd);
    vec3 dir = normalize(fwd + right * s.x * 0.290323 + up * s.y * 0.163306);
    vec3 sum = vec3(0.0);
    // Which log stands nearest here: only its flames may pass in front of it, the others' stay behind.
    float nearest = 9.0, fed = 0.0;
    for (int i = 0; i < 14; i++) {
        if (segA[i].w <= 0.0) break;
        vec3 a = segA[i].xyz, d = segB[i].xyz - a; float len = max(length(d), 1e-4); d /= len;
        vec3 w = a - EYE; float c = dot(dir, d);
        float along = clamp((c * dot(w, dir) - dot(w, d)) / max(1.0 - c * c, 0.05), 0.0, len);
        vec3 heart = a + d * along; float far = dot(heart - EYE, dir);
        if (length(EYE + dir * far - heart) < segA[i].w * 1.05) nearest = min(nearest, far);
        fed += gasOf(sinceAt(0.0, 0.3, i, 0.5)) * segR[i].z;
    }
    for (int i = 0; i < 14; i++) {
        float left = segA[i].w;
        if (left <= 0.0) break;
        vec3 a = segA[i].xyz, d = segB[i].xyz - a; float len = max(length(d), 1e-4); d /= len;
        // Where the line of sight passes closest to the heart of the log.
        vec3 w = a - EYE; float c = dot(dir, d);
        float along = clamp((c * dot(w, dir) - dot(w, d)) / max(1.0 - c * c, 0.05), 0.0, len);
        vec3 heart = a + d * along; float far = dot(heart - EYE, dir);
        vec3 off = EYE + dir * far - heart; float miss = length(off);
        float mean = clamp(sinceAt(mix(segU[i].x, segU[i].y, along / len), 0.0, i, 0.5) * 1.55, 0.0, 1.0);
        float r = left * 0.97 * (1.0 - 0.34 * smoothstep(0.20, 1.0, mean));
        if (miss > r + 0.05) continue;
        bool face = miss < r;
        vec3 p = face ? EYE + dir * (far - sqrt(r * r - miss * miss)) : heart + off * (r / miss);
        Spot q = spotOn(p, i);
        float since = sinceAt(q.u, q.under, i, textureLod(reliefTex, skinAt(q, i), 4.0).b);
        float gas = gasOf(since) * segR[i].z * (0.15 + 0.85 * ventAt(q.u, q.v, i)) * step(abs(q.along), q.half_ + 0.005);
        // Wood thrown on a fire doesn't smother it: the flames of what burns under and behind come up through the gaps, and round it.
        float own = gasOf(sinceAt(0.0, 0.3, i, 0.5)) * segR[i].z;
        // One still in the air has yet to be touched by the fire.
        if (!face && segR[i].z > 0.0) gas = max(gas, min(fed - own, 1.0) * 0.80 * smoothstep(0.36, 0.10, abs(q.u)) * (1.0 - own));
        // Over the face that shows, thin and mostly from low down; along the top and the underside, thick.
        vec3 on;
        if (face) {
            float edge = 1.0 - smoothstep(0.0, 0.010, r - miss);
            on = (p.y > SHEETS.x ? vec3(1, 0, 0) : (p.y > SHEETS.y ? vec3(0, 1, 0) : vec3(0, 0, 1))) * 0.28 * smoothstep(0.0, 0.85, q.under);
            on = max(on, exp(-pow2(vec3(0.165, 0.0, -0.185) - heart.y) / 0.020) * edge);
        } else {
            float skin = (miss - r) / 0.014;
            on = exp(-pow2(vec3(0.165, 0.0, -0.185) - heart.y) / 0.020) * exp(-skin * skin);
        }
        if (far > nearest + 0.02) on = vec3(on.x, max(on.y, on.z), 0.0);
        sum = max(sum, on * gas);
    }
    // Small flames of the coals' own.
    vec3 z = (EYE.z + dir.z * (SHEETS - EYE.y) / dir.y - (0.030 + bed.x)) / 0.012;
    float x = EYE.x + dir.x * (0.0 - EYE.y) / dir.y;
    sum = max(sum, vec3(0.16, 0.16, 0.05) * bed.z * exp(-0.5 * z * z) * smoothstep(0.30, 0.10, abs(x)));
    color = vec4(min(sum, 1.0), 1.0);
}
