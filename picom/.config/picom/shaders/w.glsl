#version 330
// ========================================================================
// PICOM STANDARD UNIFORMS & INPUTS
// ========================================================================
in vec2 texcoord;             
uniform float opacity;        
uniform sampler2D tex;        
// We need these used by default_post_processing:
uniform float corner_radius; 
uniform float dim;
uniform bool invert_color;
uniform sampler2D brightness;
uniform float max_brightness;

vec4 default_post_processing(vec4 c);


// ========================================================================
// CUSTOM UNIFORMS
// ========================================================================
uniform sampler2D back_tex;      // Texture of the entire scene (Background)
uniform vec2 window_offset;      // Screen-space (x, y) of the window's top-left corner
uniform vec2 screen_size;        // Total screen dimensions (W, H)

// ========================================================================
// SHADER ENTRY POINT
// ========================================================================
vec4 window_shader() {
    vec2 window_texsize = textureSize(tex, 0);

    vec4 fg_color = texture(tex, texcoord / window_texsize);

    vec2 screen_pixel_coord = texcoord + window_offset;
    vec2 normalized_back_texcoord = screen_pixel_coord / screen_size;
    normalized_back_texcoord.y = 1.0 - normalized_back_texcoord.y; 

    vec4 bg_color = texture(back_tex, normalized_back_texcoord);
     
    return default_post_processing(bg_color  * vec4(1.0,0.0,0.0, bg_color.a));
}