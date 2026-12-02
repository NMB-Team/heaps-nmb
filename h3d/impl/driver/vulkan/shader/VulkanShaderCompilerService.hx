package h3d.impl.driver.vulkan.shader;

#if (bael && gfx_vulkan)
import h3d.impl.driver.vulkan.shader.VulkanShaderAbi.VulkanShaderAbi;
import h3d.impl.driver.vulkan.shader.VulkanShaderAbi.VulkanShaderStage;
import bael.vulkan.internal.VulkanBindings.ShaderKind;
import bael.vulkan.shader.ShaderCompiler;
import bael.vulkan.shader.ShaderCompiler.ShaderCompileRequest;
import bael.vulkan.shader.ShaderCompiler.ShaderOptimizationMode;
import bael.vulkan.shader.SpirvReflection;

class VulkanCompiledStageSource {
	public final stage:VulkanShaderStage;
	public final sourceName:String;
	public final entryPoint:String;
	public final source:String;
	public final sourceHash:String;
	public final spirv:haxe.io.Bytes;
	public final spirvHash:String;
	public final reflection:SpirvReflection;

	public function new(stage, sourceName, entryPoint, source, sourceHash, spirv, spirvHash, reflection) {
		this.stage = stage;
		this.sourceName = sourceName;
		this.entryPoint = entryPoint;
		this.source = source;
		this.sourceHash = sourceHash;
		this.spirv = spirv;
		this.spirvHash = spirvHash;
		this.reflection = reflection;
	}
}

class VulkanCompiledProgramData {
	public final cacheKey:String;
	public final stages:Array<VulkanCompiledStageSource>;

	public function new(cacheKey:String, stages:Array<VulkanCompiledStageSource>) {
		this.cacheKey = cacheKey;
		this.stages = stages.copy();
	}

	public function requireStage(stage:VulkanShaderStage):VulkanCompiledStageSource {
		for (value in stages)
			if (value.stage == stage)
				return value;
		throw 'Compiled Vulkan shader program $cacheKey has no ${VulkanShaderAbi.stageName(stage)} stage';
	}
}

private typedef GeneratedStage = {
	var stage:VulkanShaderStage;
	var kind:ShaderKind;
	var sourceName:String;
	var source:String;
	var sourceHash:String;
}

private typedef CachedProgram = {
	var program:VulkanCompiledProgramData;
	var bytes:Float;
	var previous:Null<CachedProgram>;
	var next:Null<CachedProgram>;
}

class VulkanShaderCompilerService {
	final compiler = new ShaderCompiler();
	final cache:Map<String, CachedProgram> = new Map();
	final cacheBudget:Float;
	var cacheBytes = 0.;
	var oldest:Null<CachedProgram>;
	var newest:Null<CachedProgram>;
	final optimization:ShaderOptimizationMode;
	final debugInfo:Bool;
	final core13:Bool;
	final storageImageWriteWithoutFormat:Bool;

	public function new(core13:Bool = true, ?cacheBudgetBytes:Int, storageImageWriteWithoutFormat = false) {
		if (cacheBudgetBytes == null) {
			final configured = Sys.getEnv("VULKAN_SHADER_CACHE_BYTES");
			cacheBudgetBytes = configured == null ? 64 * 1024 * 1024 : Std.parseInt(configured);
		}
		if (cacheBudgetBytes == null || cacheBudgetBytes < 0)
			throw "Vulkan shader cache budget must be a non-negative byte count";
		cacheBudget = cacheBudgetBytes;
		this.core13 = core13;
		this.storageImageWriteWithoutFormat = storageImageWriteWithoutFormat;
		#if debug
		optimization = None;
		debugInfo = true;
		#else
		optimization = Performance;
		debugInfo = false;
		#end
	}

	public function compile(shader:hxsl.RuntimeShader, abi:VulkanShaderAbi):VulkanCompiledProgramData {
		final generated = generate(shader, abi);
		final cacheKey = makeCacheKey(shader, abi, generated);
		final cached = cache.get(cacheKey);
		if (cached != null) {
			hxd.MintaTrace.shaderCacheHit();
			touch(cached);
			return cached.program;
		}
		hxd.MintaTrace.shaderCacheMiss();
		final miss = hxsl.ShaderMiss.report(shader);

		final stages = [];
		for (stage in generated) {
			saveGeneratedArtifact(stage, cacheKey);
			final request = new ShaderCompileRequest(stage.source, stage.sourceName, "main", stage.kind, core13 ? Vulkan13 : Vulkan12, core13 ? Spirv16 : Spirv15,
				optimization, debugInfo, true);
			final tracing = hxd.MintaTrace.enabled();
			if (tracing) { hxd.MintaTrace.shaderCompile(); hxd.MintaTrace.begin("nipa.shader", "Shader Compile"); }
			final result = try compiler.compile(request) catch (error:Dynamic) {
				if (tracing) hxd.MintaTrace.end("nipa.shader");
				throw "Failed to compile Vulkan shader:\n" + (miss != null ? miss + "\n" : "") + stage.source + "\n\n" + error;
			};
			if (tracing) hxd.MintaTrace.end("nipa.shader");
			if (!result.succeeded) {
				saveFailureArtifact(stage, cacheKey);
				throw 'Vulkan shader compilation failed: program=${shader.signature}, stage=${VulkanShaderAbi.stageName(stage.stage)}, '
					+ 'source=${stage.sourceName}, entry=main, target=${core13 ? "Vulkan 1.3/SPIR-V 1.6" : "Vulkan 1.2/SPIR-V 1.5"}, status=${result.status}, '
					+ 'warnings=${result.warnings}, errors=${result.errors}\n' + (miss != null ? miss + "\n" : "") + stage.source + '\n${result.diagnostics}';
			}
			final spirv = result.spirv;
			final reflection = try SpirvReflection.reflect(spirv, core13 ? Vulkan13 : Vulkan12) catch (error:Dynamic) {
				saveFailureArtifact(stage, cacheKey);
				throw 'Vulkan SPIR-V validation/reflection failed: program=${shader.signature}, stage=${VulkanShaderAbi.stageName(stage.stage)}, '
					+ 'source=${stage.sourceName}, target=${core13 ? "Vulkan 1.3/SPIR-V 1.6" : "Vulkan 1.2/SPIR-V 1.5"}: $error';
			};
			VulkanShaderAbiVerifier.verifyStage(abi, stage.stage, reflection);
			final compiled = new VulkanCompiledStageSource(stage.stage, stage.sourceName, "main", stage.source, stage.sourceHash,
				spirv, haxe.crypto.Sha256.make(spirv).toHex(), reflection);
			stages.push(compiled);
			saveSuccessArtifacts(compiled, cacheKey);
		}
		if (shader.mode != Compute)
			VulkanShaderAbiVerifier.verifyGraphicsLink(findReflection(stages, Vertex), findReflection(stages, Fragment));
		final program = new VulkanCompiledProgramData(cacheKey, stages);
		retain(program);
		return program;
	}

	public function dispose() {
		compiler.dispose();
		cache.clear();
		oldest = newest = null;
		cacheBytes = 0.;
	}

	function touch(entry:CachedProgram) {
		if (entry == newest)
			return;
		if (entry.previous == null)
			oldest = entry.next;
		else
			entry.previous.next = entry.next;
		entry.next.previous = entry.previous;
		entry.previous = newest;
		entry.next = null;
		newest.next = entry;
		newest = entry;
	}

	function retain(program:VulkanCompiledProgramData) {
		if (cacheBudget == 0)
			return;
		final bytes = programBytes(program);
		if (bytes > cacheBudget)
			return;
		while (cacheBytes + bytes > cacheBudget) {
			final entry = oldest;
			cache.remove(entry.program.cacheKey);
			cacheBytes -= entry.bytes;
			oldest = entry.next;
			if (oldest == null)
				newest = null;
			else
				oldest.previous = null;
		}
		final entry:CachedProgram = {program: program, bytes: bytes, previous: newest, next: null};
		if (newest == null)
			oldest = entry;
		else
			newest.next = entry;
		newest = entry;
		cache.set(program.cacheKey, entry);
		cacheBytes += bytes;
	}

	static function stringBytes(value:Null<String>):Float {
		return value == null ? 0. : 32. + 2. * (value.length + 1);
	}

	static function numericBytes(value:bael.vulkan.shader.SpirvReflection.SpirvNumericTraits):Float {
		return 128. + 8. * value.arrayDimensions.length;
	}

	static function blockBytes(value:bael.vulkan.shader.SpirvReflection.SpirvBlockVariable):Float {
		var bytes = 160. + stringBytes(value.name) + stringBytes(value.typeName) + numericBytes(value.numeric) + 16. * value.members.length;
		for (member in value.members)
			bytes += blockBytes(member);
		return bytes;
	}

	static function programBytes(program:VulkanCompiledProgramData):Float {
		var bytes = 256. + stringBytes(program.cacheKey) + 16. * program.stages.length;
		for (stage in program.stages) {
			bytes += 128. + stringBytes(stage.sourceName) + stringBytes(stage.entryPoint) + stringBytes(stage.source)
				+ stringBytes(stage.sourceHash) + stringBytes(stage.spirvHash) + 64. + stage.spirv.length;
			final reflection = stage.reflection;
			bytes += 256. + stringBytes(reflection.entryPoint) + 16. * (reflection.descriptorSets.length
				+ reflection.pushConstantBlocks.length + reflection.inputs.length + reflection.outputs.length);
			for (set in reflection.descriptorSets) {
				bytes += 64. + 16. * set.bindings.length;
				for (binding in set.bindings)
					bytes += 192. + stringBytes(binding.name) + 8. * binding.arrayDimensions.length + blockBytes(binding.block);
			}
			for (block in reflection.pushConstantBlocks)
				bytes += blockBytes(block);
			for (input in reflection.inputs)
				bytes += 128. + stringBytes(input.name) + stringBytes(input.semantic) + stringBytes(input.typeName) + numericBytes(input.numeric);
			for (output in reflection.outputs)
				bytes += 128. + stringBytes(output.name) + stringBytes(output.semantic) + stringBytes(output.typeName) + numericBytes(output.numeric);
		}
		return bytes;
	}

	function generate(shader:hxsl.RuntimeShader, abi:VulkanShaderAbi):Array<GeneratedStage> {
		final identity = haxe.crypto.Sha256.encode(shader.signature == null ? Std.string(shader.id) : shader.signature).substr(0, 16);
		final result = [];
		if (shader.mode == Compute)
			result.push(generateStage(shader.compute, Compute, ShaderKind.Compute, identity, abi));
		else {
			result.push(generateStage(shader.vertex, Vertex, ShaderKind.Vertex, identity, abi));
			result.push(generateStage(shader.fragment, Fragment, ShaderKind.Fragment, identity, abi));
		}
		return result;
	}

	function generateStage(data:hxsl.RuntimeShader.RuntimeShaderData, stage:VulkanShaderStage, kind:ShaderKind, identity:String, abi:VulkanShaderAbi):GeneratedStage {
		final output = new hxsl.GlslOut();
		output.version = 450;
		output.isVulkan = true;
		output.storageImageWriteWithoutFormat = storageImageWriteWithoutFormat;
		output.vulkanLayout = abi.glslLayout(stage);
		final source = output.run(data.data);
		final stageName = VulkanShaderAbi.stageName(stage).toLowerCase();
		return {
			stage: stage,
			kind: kind,
			sourceName: 'hxsl-$identity-$stageName.glsl',
			source: source,
			sourceHash: haxe.crypto.Sha256.encode(source),
		};
	}

	function makeCacheKey(shader:hxsl.RuntimeShader, abi:VulkanShaderAbi, stages:Array<GeneratedStage>):String {
		final identity = shader.signature == null ? 'runtime:${shader.id}' : shader.signature;
		final sourceHashes = [for (stage in stages) '${stage.stage}:${stage.sourceHash}'].join("|");
		final options = 'vulkan=${core13 ? "1.3" : "1.2"}|spirv=${core13 ? "1.6" : "1.5"}|optimization=$optimization|debug=$debugInfo|warningsAsErrors=true';
		return haxe.crypto.Sha256.encode('$identity|sources=$sourceHashes|abi=${abi.version}|$options|capabilities=${VulkanShaderAbi.CAPABILITY_MODE}');
	}

	static function findReflection(stages:Array<VulkanCompiledStageSource>, stage:VulkanShaderStage):SpirvReflection {
		for (value in stages)
			if (value.stage == stage)
				return value.reflection;
		throw 'Missing ${VulkanShaderAbi.stageName(stage)} reflection';
	}

	static function artifactDirectory():Null<String> {
		#if sys
		final root = Sys.getEnv("VULKAN_SHADER_ARTIFACT_DIR");
		if (root != null && root.length != 0)
			return root;
		final runDirectory = Sys.getEnv("VERIFY_RUN_DIR");
		return runDirectory == null || runDirectory.length == 0 ? null : haxe.io.Path.join([runDirectory, "shaders"]);
		#else
		return null;
		#end
	}

	static function saveFailureArtifact(stage:GeneratedStage, cacheKey:String) {
		#if sys
		final directory = artifactDirectory();
		if (directory == null)
			return;
		sys.FileSystem.createDirectory(directory);
		final name = '${cacheKey.substr(0, 16)}-${VulkanShaderAbi.stageName(stage.stage).toLowerCase()}';
		sys.io.File.saveContent(haxe.io.Path.join([directory, '$name.glsl']), stage.source);
		#end
	}

	static function saveGeneratedArtifact(stage:GeneratedStage, cacheKey:String) {
		#if (sys && debug)
		final directory = artifactDirectory();
		if (directory == null)
			return;
		sys.FileSystem.createDirectory(directory);
		final name = '${cacheKey.substr(0, 16)}-${VulkanShaderAbi.stageName(stage.stage).toLowerCase()}';
		sys.io.File.saveContent(haxe.io.Path.join([directory, '$name.glsl']), stage.source);
		#end
	}

	static function saveSuccessArtifacts(stage:VulkanCompiledStageSource, cacheKey:String) {
		#if (sys && debug)
		final directory = artifactDirectory();
		if (directory == null)
			return;
		sys.FileSystem.createDirectory(directory);
		final name = '${cacheKey.substr(0, 16)}-${VulkanShaderAbi.stageName(stage.stage).toLowerCase()}';
		sys.io.File.saveContent(haxe.io.Path.join([directory, '$name.glsl']), stage.source);
		sys.io.File.saveBytes(haxe.io.Path.join([directory, '$name.spv']), stage.spirv);
		sys.io.File.saveContent(haxe.io.Path.join([directory, '$name.reflection.json']), haxe.Json.stringify(stage.reflection, null, "  "));
		#end
	}
}
#end
