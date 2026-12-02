local Shaders = {}

Shaders.dropShadow = love.graphics.newShader[[
    vec4 effect(vec4 color, Image texture, vec2 texture_coords, vec2 screen_coords) {
        vec4 texcolor = Texel(texture, texture_coords);
        return vec4(0.0, 0.05, 0.02, texcolor.a * 0.5);
    }
]]

Shaders.feltGradient = love.graphics.newShader[[
    vec4 effect(vec4 color, Image texture, vec2 texture_coords, vec2 screen_coords) {
        // 1. Sample the actual fabric image pixels
        vec4 texColor = Texel(texture, texture_coords);
        
        // 2. Calculate your gradient distance
        float dist = distance(texture_coords, vec2(0.5, 0.5));
        
        // 3. Define your green tones
        vec3 centerColor = vec3(0.05, 0.35, 0.15); 
        vec3 edgeColor = vec3(0.01, 0.12, 0.04);
        vec3 gradient = mix(centerColor, edgeColor, dist * 1.2);
        vec3 tinted = texColor.rgb * gradient;

        // 4. Multiply the fabric texture by the green gradient
        // This tints the image while keeping its details
        return vec4(mix(tinted, texColor.rgb,0.3), texColor.a);
    }
]]

Shaders.backgroundSwirl = love.graphics.newShader[[
    extern float time;
    extern vec3 colLight;
    extern vec3 colMid;
    extern vec3 colDark;

    vec4 effect(vec4 color, Image tex, vec2 uv, vec2 sc) {
        // centered coordinates, widescreen aspect, zoomed out
        vec2 p = (uv - 0.5) * vec2(1.7778, 1.0) * 2.5;
        float t = time * 0.12;

        // domain warp: this loop is what creates the swirl
        for (int i = 1; i < 5; i++) {
            float fi = float(i);
            p += vec2(0.7 / fi * sin(fi * p.y + t),
                      0.7 / fi * cos(fi * p.x + t * 1.3));
        }

        float v = 0.5 + 0.5 * sin(p.x + p.y);
        // v = floor(v * 4.0) / 4.0;   // uncomment for a banded pixel-art look

        vec3 col = mix(colDark, colMid, smoothstep(0.0, 0.6, v));
        col = mix(col, colLight, smoothstep(0.55, 1.0, v) * 0.6);

        // soft vignette
        float d = distance(uv, vec2(0.5));
        col *= 1.0 - 0.35 * smoothstep(0.35, 0.85, d);

        // grain to prevent banding
        float n = fract(sin(dot(sc, vec2(12.9898, 78.233))) * 43758.5453);
        col += (n - 0.5) * 0.015;

        return vec4(col, 1.0);
    }
]]

return Shaders
