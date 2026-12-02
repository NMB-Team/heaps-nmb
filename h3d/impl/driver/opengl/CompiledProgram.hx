package h3d.impl.driver.opengl;

#if (js || usegl || (bael && (gfx_opengl || (!gfx_dx11 && !gfx_dx12 && !gfx_vulkan))))
#if js
private typedef Program = js.html.webgl.Program;
#elseif bael
private typedef Program = bael.opengl.shader.Shaders.Program;
#elseif usegl
private typedef Program = haxe.GLTypes.Program;
#end

@:noCompletion
class CompiledProgram {
	public var p : Program;
	public var vertex : CompiledShader;
	public var fragment : CompiledShader;
	public var format : hxd.BufferFormat;
	public var attribs : Array<CompiledAttribute>;
	public var hasAttribIndex : Int;

	public function new() {
	}
}
#end
