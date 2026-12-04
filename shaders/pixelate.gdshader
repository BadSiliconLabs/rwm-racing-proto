// Post effect for the low-resolution 3D view: limited palette with ordered
// (Bayer) dithering, applied at the low internal resolution so each dithered
// pixel becomes a crisp block when upscaled with nearest filtering.
shader_type canvas_item;

uniform bool enabled = true;
uniform float levels = 24.0;      // colour steps per channel
uniform float dither_amount = 0.7;
uniform float saturation = 1.05;

const float BAYER[16] = float[16](
	0.0, 8.0, 2.0, 10.0,
	12.0, 4.0, 14.0, 6.0,
	3.0, 11.0, 1.0, 9.0,
	15.0, 7.0, 13.0, 5.0);

void fragment() {
	vec4 c = texture(TEXTURE, UV);
	if (enabled) {
		float l = dot(c.rgb, vec3(0.299, 0.587, 0.114));
		c.rgb = mix(vec3(l), c.rgb, saturation);
		ivec2 p = ivec2(floor(UV / TEXTURE_PIXEL_SIZE));
		float b = BAYER[(p.x % 4) + (p.y % 4) * 4] / 16.0 - 0.5;
		c.rgb = floor(c.rgb * levels + b * dither_amount + 0.5) / levels;
	}
	COLOR = c;
}
