shader_type canvas_item;
render_mode unshaded;

// 由角色动画时钟驱动，游戏暂停时火苗和眨眼也同步暂停。
uniform float age = 0.0;
varying vec4 tint;

void vertex() {
	tint = COLOR;
}

void fragment() {
	// 原图 24×24。只移动火舌上部的像素行，脸和两旁的星点保持稳定。
	vec2 p = floor(UV / TEXTURE_PIXEL_SIZE);
	vec2 uv = UV;
	float frame = floor(age * 10.0);
	if (p.y < 10.0 && p.x >= 9.0 && p.x <= 18.0) {
		float wave = sin(frame * 0.72 + p.y * 0.38);
		uv.x += round(wave * (10.0 - p.y) * 0.23) * TEXTURE_PIXEL_SIZE.x;
	}
	vec4 flame = texture(TEXTURE, uv);
	bool eye = (p.x == 8.0 || p.x == 9.0 || p.x == 14.0 || p.x == 15.0);
	if (eye && p.y == 16.0 && mod(age + 1.55, 3.1) < 0.13) {
		flame = texture(TEXTURE, UV + vec2(0.0, 2.0 * TEXTURE_PIXEL_SIZE.y));
	}
	COLOR = flame * tint;
}
