package h3d.impl.driver.dx12;

#if (bael && gfx_dx12)

#if (gfx_d3d12_transient_aliasing && (!gfx_d3d12ma || console))
#error "gfx_d3d12_transient_aliasing requires gfx_d3d12ma on desktop"
#end

#if (hl_ver < version("1.14.0"))
#error "DX12Driver requires at least -D hl_ver=1.14.0"
#end

import h3d.impl.driver.Feature;
import h3d.impl.driver.GPUBuffer;
import h3d.impl.driver.Query;
import h3d.impl.driver.QueryKind;
import h3d.impl.driver.Texture;
import h3d.impl.Upscaling;

import bael.d3d12.Types.Address;
import bael.d3d12.Types.Box;
import bael.d3d12.Types.ClearValue;
import bael.d3d12.Types.DxgiFormat;
import bael.d3d12.command.Commands.CommandAllocator;
import bael.d3d12.command.Commands.CommandList;
import bael.d3d12.command.Commands.CommandQueue;
import bael.d3d12.command.Commands.CommandSignature;
import bael.d3d12.command.Commands.CommandSignatureDesc;
import bael.d3d12.command.Commands.Fence;
import bael.d3d12.command.Commands.IndexBufferView;
import bael.d3d12.command.Commands.IndirectArgumentDesc;
import bael.d3d12.command.Commands.VertexBufferView;
import bael.d3d12.command.Commands.WaitEvent;
import bael.d3d12.descriptor.DescriptorHeap.DescriptorRange;
import bael.d3d12.descriptor.ResourceViews.Dx12ShaderResourceViewDesc;
import bael.d3d12.descriptor.ResourceViews.RenderTargetViewDesc;
import bael.d3d12.descriptor.ResourceViews.ShaderComponentMapping;
import bael.d3d12.descriptor.ResourceViews.Tex2DArraySRV;
import bael.d3d12.descriptor.ResourceViews.Tex2DSRV;
import bael.d3d12.descriptor.ResourceViews.Tex3DSRV;
import bael.d3d12.descriptor.ResourceViews.TexCubeSRV;
import bael.d3d12.internal.D3D12Bindings as Driver;
import bael.d3d12.internal.D3D12Bindings.Constant;
import bael.d3d12.Types.Device;
import bael.d3d12.Types.Factory;
import bael.d3d12.Types.SwapChain;
import bael.d3d12.DriverFlags;
import bael.d3d12.internal.D3D12Bindings.Dx12DriverInstance;
import bael.d3d12.internal.D3D12Bindings.InfoQueueFilter;
import bael.d3d12.internal.D3D12Bindings.QueryVideoMemoryInfo;
import bael.d3d12.pipeline.InputLayout.InputElementDesc;
import bael.d3d12.pipeline.Pipeline.ComputePipelineStateDesc;
import bael.d3d12.pipeline.Pipeline.Dx12Blend;
import bael.d3d12.pipeline.Pipeline.Dx12BlendOp;
import bael.d3d12.pipeline.Pipeline.Dx12ComparisonFunc;
import bael.d3d12.pipeline.Pipeline.Dx12CullMode;
import bael.d3d12.pipeline.Pipeline.Dx12SamplerDesc;
import bael.d3d12.pipeline.Pipeline.Dx12StencilOp;
import bael.d3d12.pipeline.Pipeline.GraphicsPipelineStateDesc;
import bael.d3d12.pipeline.Pipeline.PipelineState;
import bael.d3d12.pipeline.RootSignature.RootParameterConstants;
import bael.d3d12.pipeline.RootSignature.RootParameterDescriptorTable;
import bael.d3d12.pipeline.RootSignature.RootSignature;
import bael.d3d12.pipeline.RootSignature.RootSignatureDesc;
import bael.d3d12.pipeline.RootSignature.RootSignatureFlag;
import bael.d3d12.query.Queries.QueryHeapDesc;
import bael.d3d12.resource.Resources.Dx12Resource;
import bael.d3d12.resource.Resources.GpuResource;
import bael.d3d12.resource.Resources.HeapProperties;
import bael.d3d12.resource.Resources.HeapFlag.CREATE_NOT_ZEROED;
import bael.d3d12.resource.Resources.ResourceBarrier;
import bael.d3d12.resource.Resources.ResourceDesc;
import bael.d3d12.resource.Resources.ResourceFlag;
import bael.d3d12.resource.Resources.ResourceState;
import bael.d3d12.shader.ShaderCompiler;

#if (gfx_d3d12ma && !console)
import bael.d3d12.memory.D3D12MemoryAllocator;
import h3d.impl.driver.dx12.resource.ManagedBuffer;
import h3d.impl.driver.dx12.resource.ManagedTexture;
#end

import haxe.Int64;
import h3d.mat.Pass;
import h3d.mat.Stencil;
import haxe.MainLoop;
import h3d.impl.allocator.Allocator;
import h3d.impl.allocator.BlockAllocator;
import h3d.impl.allocator.MemoryBlock;
import h3d.impl.allocator.ScalePolicy;
import h3d.impl.driver.dx12.descriptor.BlockHeap;
import h3d.impl.driver.dx12.descriptor.ScratchHeap;
import h3d.impl.driver.dx12.descriptor.ScratchHeapArray;
import h3d.impl.driver.dx12.frame.DX12Frame;
import h3d.impl.driver.dx12.memory.BufferMemoryType;
import h3d.impl.driver.dx12.memory.HeapMemoryType;
import h3d.impl.driver.dx12.memory.ResourceAllocator;
import h3d.impl.driver.dx12.query.QueryData;
import h3d.impl.driver.dx12.readback.AsyncReadbackRequest;
import h3d.impl.driver.dx12.resource.BufferData;
import h3d.impl.driver.dx12.resource.ResourceData;
import h3d.impl.driver.dx12.resource.TextureData;
import h3d.impl.driver.dx12.shader.CompiledShader;
import h3d.impl.driver.dx12.shader.ShaderRegisters;
import h3d.impl.driver.dx12.shader.ShaderRegisters.TextureTable;
import h3d.impl.driver.dx12.TempObjects;


class DX12Driver extends h3d.impl.driver.Driver {

	static inline function copyDescriptorsSimple(count:Int, dst:Address, src:Address, type:bael.d3d12.descriptor.DescriptorHeap.DescriptorHeapType) {
		#if dx12_descriptor_profile
		var started = haxe.Timer.stamp();
		#end
		Driver.copyDescriptorsSimple(count, dst, src, type);
		#if dx12_descriptor_profile
		h3d.impl.driver.dx12.descriptor.DescriptorHeapBase.copyCalls++;
		h3d.impl.driver.dx12.descriptor.DescriptorHeapBase.copiedDescriptors += count;
		h3d.impl.driver.dx12.descriptor.DescriptorHeapBase.copySeconds += haxe.Timer.stamp() - started;
		#end
	}

	var pipelineBuilder = new PipelineCache.PipelineBuilder();

	var driver : Dx12DriverInstance;
	var hasDeviceError = false;
	var window : bael.Window;
	var contextLost = new Map<h3d.Engine, Void -> Void>();
	var frames : Array<DX12Frame>;
	var frame : DX12Frame;
	var textureAlloc : ResourceAllocator;
	var bufferAlloc : ResourceAllocator;
	#if (gfx_d3d12ma && !console)
	var gpuAllocator : AllocatorHandle;
	var managedBuffers : Map<ManagedBuffer, Bool> = [];
	var managedTextures : Map<ManagedTexture, Bool> = [];
	#end
	var fence : Fence;
	var fenceEvent : WaitEvent;

	var renderTargetViews : ScratchHeap;
	var depthStenciViews : ScratchHeap;
	var cpuSrvHeap : BlockHeap;
	var cpuSamplerHeap : ScratchHeap;
	var cpuSamplersIndex : Map<Int, Int>;
	var bindlessSrvHeap : BlockHeap;
	var bindlessSamplerHeap : BlockHeap;
	var indirectCommand : CommandSignature;

	var currentFrame : Int;
	var fenceValue : Int64 = 0;
	var currentPass : h3d.mat.Pass;

	var currentWidth : Int;
	var currentHeight : Int;

	var currentShader : CompiledShader;
	var compiledShaders : Map<Int,CompiledShader>;
	var compiler : ShaderCompiler;
	var currentIndex : BufferData;
	var currentVertex : BufferData;
	var currentVertexFormat : hxd.BufferFormat;
	var currentVertexShader : CompiledShader;
	#if nipa_mt_hxsl_cache
	var compileMutex  = new sys.thread.Mutex();
	var shaderBinaryMutex  = new sys.thread.Mutex();
	var compilingCount = 0;
	var releaseQueue : Array<hxsl.RuntimeShader> = [];
	#end
	var psoConfigCache : PipelineCache.PipelineConfigCache;

	var tmp : TempObjects;
	var currentRenderTargets : Array<h3d.mat.Texture> = [];
	var currentDepth : h3d.mat.Texture;
	var defaultDepth : h3d.mat.Texture;
	var depthEnabled = true;
	var curStencilRef : Int = -1;
	var lastRtvDesc : RenderTargetViewDesc;
	var currentColorMip = 0;
	var defaultTargetViews = false;
	var currentTargetLayer = 0;
	var currentDepthBinding : h3d.Engine.DepthBinding = ReadWrite;
	var rtWidth : Int;
	var rtHeight : Int;
	var viewportDirty : Bool = true;
	var frameCount : Int;
	var tsFreq : haxe.Int64;
	var heapCount : Int;
	var paramsGeneration = 0;
	var currentPipelineState : PipelineState;
	var lastVertexGlobalBind : Int = -1;
	var lastFragmentGlobalBind : Int = -1;
	var lastGlobalsShader : CompiledShader;
	var needUAVBarrier : Bool = false;
	var useDepthClamp : Bool = false;
	var useSM6_6 = false;
	var errorTex : h3d.mat.Texture;
	var textureHandles : Map<h3d.mat.Texture, Map<Int, h3d.mat.TextureHandle>> = [];
	var samplerHandles : Map<Int, Int> = [];

	var copyQueue : CommandQueue;
	var directQueue : CommandQueue;
	var copyFence : Fence;
	var copyFenceValue : Int64;

	var asyncCopyCommandList : CommandList;
	var asyncCopyAllocator : CommandAllocator;
	var asyncCopyEvent : MainEvent;
	var waitingAsyncCopy : Bool;
	var asyncReadbackQueue : Array<AsyncReadbackRequest> = [];
	var currentRequests : Array<AsyncReadbackRequest> = [];
	var asyncReadbackBuffer : GpuResource;
	var asyncReadbackBufferSize : Int = 0;
	var asyncReadbackIdleFrames = 0;
	#if gpu_memory_benchmark
	var benchmarkReadbackCreations = 0;
	var benchmarkReadbackDestructions = 0;
	#end

	var transitionFence : Fence;
	var transitionFenceValue : Int64;

	var asyncTransitionCommandList : CommandList;
	var asyncTransitionAllocator : CommandAllocator;

	var copyRing : GpuResource;
	var copyRingPtr : hl.Bytes;
	var copyHead = 0;
	var copyTail = 0;
	var copySubmitted = 0;
	var copySize = 0;
	var copyWaitFence : Int64 = 0;
	var copyPending : Array<{ fence : Int64, end : Int }> = [];
	var textureAlignment : Int;

	var nativeDevice : Device;
	var nativeFactory : Factory;
	var nativeQueue : CommandQueue;
	var swapChain : SwapChain;

	public static var BUFFER_HEAP_SIZE = 64 * 1024 * 1024;
	public static var BUFFER_HEAP_MAX_ALLOC = 16 * 1024 * 1024;
	public static var TEXTURE_HEAP_SIZE = 16 * 1024 * 1024;
	public static var DEFAULT_DEPTH_FORMAT : h3d.mat.Data.TextureFormat = Depth24Stencil8;
	public static var DEFAULT_DEPTH_VALUE = 1.0;
	public static var INITIAL_RT_COUNT = 1024;
	public static var INITIAL_BINDLESS_SRV_COUNT = 1024;
	public static var INITIAL_SRV_COUNT = 1024;
	public static var INITIAL_BINDLESS_SAMPLER_COUNT = 1024;
	public static var INITIAL_SAMPLER_COUNT = 1024;

	public static var INITIAL_BUFFER_ALLOCATOR_SIZE = 16 * 1024 * 1024;
	public static var COPY_BUFFER_SIZE = 64 * 1024 * 1024;
	public static var COPY_STREAM_SIZE = 512 * 1024 * 1024;
	public static var READBACK_CACHE_SIZE = 16 * 1024 * 1024;
	public static var READBACK_CACHE_IDLE_FRAMES = 120;

	public static var BUFFER_COUNT = #if console 3 #else 2 #end;
	public static var DEVICE_NAME = null;
	public static var generation(default, null) = 0;
	public static var DEBUG = false; // requires dxil.dll when set to true
	public static var DRED = false;
	public static var SUPPRESSED_MESSAGE_IDS : Array<Int> = [];

	@:allow(h3d.impl)
	@:allow(h3d.impl.driver.dx12.descriptor)
	static function allocCheck<T>( f : Void -> T ) {
		var ret = f();
		if( ret == null ) {
			var mem = Engine.getCurrent().mem;
			mem.garbage();
			ret = f();
			if( ret == null ) mem.errorOutOfMemory();
		}
		return ret;
	}

	public function new() {
		window = @:privateAccess bael.Window.windows[0];
		var backends : Array<UpscalingBackend> = [];
		#if dlss_allowed backends.push(new h3d.impl.driver.dx12.upscaling.DX12DlssBackend(this)); #end
		#if fsr_allowed backends.push(new h3d.impl.driver.dx12.upscaling.DX12FsrBackend(this)); #end
		upscaling = new Upscaling(this, backends);
		reset();
		useSM6_6 = h3d.impl.driver.Driver.requestedFeatures.has(Bindless) && checkSM6_6();
	}

	override function getMemoryUsage() {
		var mem = new QueryVideoMemoryInfo();
		Driver.queryVideoMemoryInfo(0, mem);
		inline function toF( v : haxe.Int64 ) return (v / 1024).low * 1024.;
		return { total : toF(mem.budget), allocated : toF(mem.currentUsage), free : toF(mem.budget - mem.currentUsage) };
	}

	#if (gfx_d3d12ma && !console)
	public function getManagedMemoryStatistics() {
		var blocks = 0;
		var allocations = 0;
		var blockBytes : Int64 = 0;
		var allocationBytes : Int64 = 0;
		D3D12MemoryAllocator.statistics(gpuAllocator, 0, blocks, allocations, blockBytes, allocationBytes);
		var textureBytes : Int64 = 0;
		var textureCount = 0;
		for( owner in managedTextures.keys() ) {
			textureCount++;
			textureBytes += D3D12MemoryAllocator.size(owner.allocation);
		}
		return { blocks : blocks, allocations : allocations, blockBytes : blockBytes, allocationBytes : allocationBytes,
			textureCount : textureCount, textureBytes : textureBytes };
	}
	#end

	override function hasFeature(f:Feature) {
		return switch(f) {
		case Queries, BottomLeftCoords:
			false;
		case Bindless:
			useSM6_6;
		default:
			true;
		};
	}

	@:allow(h3d.impl.driver.Driver)
	static function onFeatureRequested( f : Feature ) : Bool {
		return switch(f) {
		case Queries, BottomLeftCoords:
			false;
		default:
			true;
		};
	}

	override function isSupportedFormat(fmt:h3d.mat.Data.TextureFormat):Bool {
		return true;
	}

	function checkSM6_6() : Bool {
		var hasSM6_6 = false;
		var shaderModel = new hl.Bytes(4);
		shaderModel.setI32(0, HIGHEST_SHADER_MODEL);
		Driver.checkFeatureSupport(SHADER_MODEL, shaderModel, 4);
		hasSM6_6 = cast(SHADER_MODEL_6_6, Int) <= shaderModel.getI32(0);
		return hasSM6_6;
	}

	function suppressDebugMessages() {
		var ids = SUPPRESSED_MESSAGE_IDS;
		if( ids.length == 0 ) return;
		var buf = new hl.Bytes(ids.length * 4);
		for( i in 0...ids.length )
			buf.setI32(i * 4, ids[i]);
		var filter = new InfoQueueFilter();
		filter.denyList.numIDs = ids.length;
		filter.denyList.idList = buf;
		Driver.suppressDebugMessages(filter);
	}

	function reset() {
		disposeAllocators();
		generation++;
		upscaling.beforeCreateDevice();

		compiledShaders = [];
		psoConfigCache = PipelineCache.PipelineConfigCache.get();
		psoConfigCache?.load();

		var flags = DEBUG ? DriverFlags.DebugLayer : DriverFlags.None;
		if( DRED )
			flags = flags | DriverFlags.Dred;
		driver = Driver.create(window, flags, DEVICE_NAME);
		if( DEBUG ) suppressDebugMessages();
		frames = [];
		textureAlloc = TEXTURE_HEAP_SIZE > 0 ? new ResourceAllocator(TEXTURE_HEAP_SIZE) : null;
		bufferAlloc = BUFFER_HEAP_SIZE > 0 ? new ResourceAllocator(BUFFER_HEAP_SIZE, true) : null;

		textureAlignment = Driver.getConstant(TEXTURE_DATA_PLACEMENT_ALIGNMENT);

		nativeDevice = Driver.getDevice();
		#if (gfx_d3d12ma && !console)
		var result = 0;
		gpuAllocator = D3D12MemoryAllocator.create(nativeDevice, Driver.getAdapter(), result);
		if( gpuAllocator == null )
			throw 'gfx_d3d12ma: allocator creation failed (HRESULT $result); requires Bael built with BAEL_BUILD_D3D12MA=ON';
		#end
		nativeFactory = Driver.getFactory();
		swapChain = null;
		upscaling.afterCreateDevice();

		directQueue = new CommandQueue(DIRECT);
		nativeQueue = directQueue;

		upscaling.afterCreateQueue();
		upscaling.afterCreateSwapChain();

		var policy = new ScalePolicy(INITIAL_BUFFER_ALLOCATOR_SIZE, 2);
		policy.garbageMem = function() Engine.getCurrent().mem.tryFreeMemory();

		for(i in 0...BUFFER_COUNT) {
			var f = new DX12Frame();
			f.backBuffer = new ResourceData();
			f.allocator = new CommandAllocator(DIRECT);
			f.commandList = new CommandList(DIRECT, f.allocator, null);
			f.commandList.close();
			f.copyAllocator = new CommandAllocator(COPY);
			f.copyCommandList = new CommandList(COPY, f.copyAllocator, null);
			f.copyCommandList.close();
			f.srvHeapCache = new ScratchHeapArray(CBV_SRV_UAV, INITIAL_SRV_COUNT + INITIAL_BINDLESS_SRV_COUNT);
			f.samplerHeapCache = new ScratchHeapArray(SAMPLER, INITIAL_SAMPLER_COUNT + INITIAL_BINDLESS_SAMPLER_COUNT);
			f.dynamicBufferAlloc = new BlockAllocator(new BufferMemoryType(UPLOAD, GENERIC_READ, false, "DynamicBuffer#"+i), policy);
			f.dynamicBufferAlloc.name = "DynamicBuffer#"+i;
			frames.push(f);
		}
		fence = new Fence(0, NONE);
		fenceEvent = new WaitEvent(false);
		tmp = new TempObjects();

		copyRing = allocGPU(COPY_BUFFER_SIZE, UPLOAD, GENERIC_READ);
		if( copyRing == null ) throw "Failed to allocate D3D12 copy ring";
		copyRingPtr = copyRing.map(0, null);
		copyHead = copyTail = copySubmitted = 0;
		copyWaitFence = 0;
		copyPending = [];

		copyQueue = new CommandQueue(COPY);
		copyFence = new Fence(0, NONE);
		copyFenceValue = 0;

		asyncCopyAllocator = new CommandAllocator(COPY);
		asyncCopyCommandList = new CommandList(COPY, asyncCopyAllocator, null);
		asyncCopyCommandList.close();
		asyncCopyAllocator.reset();
		asyncCopyCommandList.reset(asyncCopyAllocator, null);

		transitionFence = new Fence(0, NONE);
		transitionFenceValue = 0;

		asyncTransitionAllocator = new CommandAllocator(DIRECT);
		asyncTransitionCommandList = new CommandList(DIRECT, asyncTransitionAllocator, null);
		asyncTransitionCommandList.close();
		asyncTransitionAllocator.reset();
		asyncTransitionCommandList.reset(asyncTransitionAllocator, null);

		renderTargetViews = new ScratchHeap(RTV, INITIAL_RT_COUNT);
		depthStenciViews = new ScratchHeap(DSV, INITIAL_RT_COUNT);
		renderTargetViews.onFree = function(prev, prevSize) frame.toRelease.push(prev);
		depthStenciViews.onFree = function(prev, prevSize) frame.toRelease.push(prev);

		cpuSrvHeap = new BlockHeap(CBV_SRV_UAV, INITIAL_SRV_COUNT, false);
		cpuSrvHeap.onFree = function(prev, prevSize) @:privateAccess {
			copyDescriptorsSimple(prevSize, cpuSrvHeap.address.value, prev.getHandle(false).value, CBV_SRV_UAV);
			(prev : Dx12Resource).release();
		}

		cpuSamplerHeap = new ScratchHeap(SAMPLER, INITIAL_SAMPLER_COUNT, false);
		cpuSamplerHeap.onFree = function(prev, prevSize) @:privateAccess {
			copyDescriptorsSimple(prevSize, cpuSamplerHeap.address.value, prev.getHandle(false).value, SAMPLER);
			cpuSamplerHeap.cursor = prevSize;
			(prev : Dx12Resource).release();
		}
		cpuSamplersIndex = [];

		var desc = new CommandSignatureDesc();
		var adesc = hl.CArray.alloc(IndirectArgumentDesc, 1);
		desc.byteStride = 5 * 4;
		desc.numArgumentDescs = 1;
		desc.nodeMask = 0;
		desc.argumentDescs = adesc;
		adesc[0].type = DRAW_INDEXED;
		indirectCommand = Driver.createCommandSignature(desc,null);

		tsFreq = directQueue.getTimestampFrequency();

		compiler = new ShaderCompiler();

		resize(window.width, window.height);
	}

	function initTextureResources() {
		errorTex = new h3d.mat.Texture(1, 1, [NoAlloc], RGBA);
		errorTex.t = new TextureData();
		final errorTexture:TextureData = errorTex.t;
		errorTexture.state = errorTexture.targetState = COMMON;
		errorTex.name = "errorTex";

		var desc = new ResourceDesc();
		var flags = new haxe.EnumFlags();
		desc.dimension = TEXTURE2D;
		desc.width = 1;
		desc.height = 1;
		desc.depthOrArraySize = 1;
		desc.mipLevels = 1;
		desc.sampleDesc.count = 1;
		desc.format = R8G8B8A8_UNORM;
		tmp.heap.type = DEFAULT;
		errorTexture.res = Driver.createCommittedResource(tmp.heap, flags, desc, COMMON, null);
		errorTexture.res.setName("errorTex");
		errorTex.preventAutoDispose();

		bindlessSrvHeap = new BlockHeap(CBV_SRV_UAV, INITIAL_BINDLESS_SRV_COUNT, false);
		bindlessSrvHeap.onFree = function(prev, prevSize) @:privateAccess {
			copyDescriptorsSimple(prevSize, bindlessSrvHeap.address.value, prev.getHandle(false).value, CBV_SRV_UAV);
			flushHeaps();
			(prev : Dx12Resource).release();
		}
		var errorTexView = getCpuTexView(errorTex);
		for ( i in 0...bindlessSrvHeap.size)
			copyDescriptorsSimple(1, bindlessSrvHeap.getCpuAddressAt(i), errorTexView, CBV_SRV_UAV);

		bindlessSamplerHeap = new BlockHeap(SAMPLER, INITIAL_BINDLESS_SAMPLER_COUNT, false);
		bindlessSamplerHeap.onFree = function(prev, prevSize) @:privateAccess {
			copyDescriptorsSimple(prevSize, bindlessSamplerHeap.address.value, prev.getHandle(false).value, SAMPLER);
			flushHeaps();
			(prev : Dx12Resource).release();
		}
		var errorTexSampler = getCpuSampler(errorTex);
		for ( i in 0...bindlessSamplerHeap.size)
			copyDescriptorsSimple(1, bindlessSamplerHeap.getCpuAddressAt(i), errorTexSampler, SAMPLER);

		defaultDepth = new h3d.mat.Texture(0,0, DEFAULT_DEPTH_FORMAT);
		defaultDepth.t = new TextureData();
		currentDepth = defaultDepth;
		final depthTexture:TextureData = defaultDepth.t;
		depthTexture.state = depthTexture.targetState = DEPTH_WRITE;
		defaultDepth.name = "defaultDepth";
	}

	function beginFrame() {
		if( !waitingAsyncCopy && asyncReadbackQueue.length == 0 && asyncReadbackBuffer != null ) {
			if( ++asyncReadbackIdleFrames > READBACK_CACHE_IDLE_FRAMES )
				releaseAsyncReadbackBuffer();
		}
		frameCount = hxd.Timer.frameCount;
		currentFrame = Driver.getCurrentBackBufferIndex();
		var prevFrame = frame;
		frame = frames[currentFrame];
		frame.allocator.reset();
		frame.commandList.reset(frame.allocator, null);
		frame.dynamicBufferAlloc.reset(frame.dynamicBufferAlloc.getTotalSize() >= COPY_STREAM_SIZE);

		frame.copyAllocator.reset();
		frame.copyCommandList.reset(frame.copyAllocator, null);
		frame.copyCommandsPending = false;

		while( frame.toRelease.length > 0 )
			frame.toRelease.pop().release();
		#if (gfx_d3d12ma && !console)
		while( frame.texturesToRelease.length > 0 ) {
			var allocation = frame.texturesToRelease.pop();
			managedTextures.remove(allocation);
			allocation.release();
		}
		while( frame.allocationsToRelease.length > 0 ) {
			var allocation = frame.allocationsToRelease.pop();
			managedBuffers.remove(allocation);
			allocation.release();
		}
		#end
		while( frame.placedToFree.length > 0 ) {
			var resource = frame.placedToFree.pop();
			resource.memoryAllocator.freeResource(resource);
		}

		var errorTexView = getCpuTexView(errorTex);
		while( frame.texHandlesToRelease.length > 0 ) {
			var index = frame.texHandlesToRelease.pop();
			copyDescriptorsSimple(1, bindlessSrvHeap.getCpuAddressAt(index), errorTexView, CBV_SRV_UAV);
			bindlessSrvHeap.disposeIndex(index);
		}

		while( frame.bufHandlesToRelease.length > 0 ) {
			var h = frame.bufHandlesToRelease.pop();
			if ( h.handle != -1 ) {
				bindlessSrvHeap.disposeIndex(h.handle);
				h.handle = -1;
			}
		}
		beginQueries();

		transition(frame.backBuffer, RENDER_TARGET);
		frame.commandList.iaSetPrimitiveTopology(TRIANGLELIST);

		renderTargetViews.clear();
		depthStenciViews.clear();
		curStencilRef = -1;
		currentIndex = null;
		currentVertex = null;
		currentVertexFormat = null;
		currentVertexShader = null;
		viewportDirty = true;

		frame.backBufferView = renderTargetViews.alloc(1);
		Driver.createRenderTargetView(frame.backBuffer.res, null, frame.backBufferView);
		setRenderTarget(null);

		frame.srvHeapCache.reset();
		frame.samplerHeapCache.reset();
		flushHeaps();

		upscaling.beginFrame();
	}

	override function clear(?color:Vector4, ?depth:Float, ?stencil:Int) {
		flushTransitions();
		if( color != null ) {
			var clear = tmp.clearColor;
			clear.r = color.r;
			clear.g = color.g;
			clear.b = color.b;
			clear.a = color.a;
			var count = currentRenderTargets.length;
			var needRebind = false;
			for( i in 0...count ) {
				var tex = currentRenderTargets[i];
				final prev : TextureData = tex.t;
				// recreating a texture would discard the contents of its other mips or slices
				if( prev.mipCount == 1 && prev.arraySize == 1 && !tex.flags.has(Is3D) && prev.setClearColor(color) ) {
					needRebind = true;
					tex.t = allocCheck(() -> allocTexture(tex));
					final newTexture:TextureData = tex.t;
					@:privateAccess newTexture.clearColorChanges = prev.clearColorChanges;
					disposeResource(prev);
					disposeTextureViews(prev);
					markUsed(tex);
					Driver.createRenderTargetView(newTexture.res, lastRtvDesc, tmp.renderTargets[i]);
				}
				tex.flags.set(WasCleared);
				frame.commandList.clearRenderTargetView(tmp.renderTargets[i], clear);
			}
			if ( needRebind )
				frame.commandList.omSetRenderTargets(count, tmp.renderTargets, true, depthEnabled ? getDepthViewFromTexture(currentRenderTargets[0], currentDepthBinding == ReadOnly) : null);
			// clear backbuffer
			if( count == 0 )
				frame.commandList.clearRenderTargetView(frame.backBufferView, clear);
		}
		if( depth != null || stencil != null )
			frame.commandList.clearDepthStencilView(tmp.depthStencils[0], depth != null ? (stencil != null ? BOTH : DEPTH) : STENCIL, (depth:Float), stencil);
	}

	function waitCopy() {
		copyQueue.signal(copyFence, ++copyFenceValue);
		copyFence.setEvent(copyFenceValue, fenceEvent);
		fenceEvent.wait(-1);
	}

	private function submitCopy() {
		frame.copyCommandList.close();
		frame.copyCommandsPending = false;
		copyQueue.executeCommandList(frame.copyCommandList);
		copyQueue.signal(copyFence, ++copyFenceValue);
		copyWaitFence = copyFenceValue;
		if( copyHead != copySubmitted ) {
			copyPending.push({ fence : copyFenceValue, end : copyHead });
			copySubmitted = copyHead;
		}
	}

	private function allocCopy( size : Int, align : Int, minSize = -1 ) {
		if( minSize < 0 ) minSize = size;
		while( true ) {
			var done = copyFence.getValue();
			while( copyPending.length > 0 && copyPending[0].fence <= done )
				copyTail = copyPending.shift().end;
			if( copyPending.length == 0 && copyHead == copyTail )
				copyHead = copyTail = copySubmitted = 0;
			var pos = copyHead;
			if( pos % align != 0 ) pos += align - pos % align;
			if( copyHead >= copyTail ) {
				copySize = hxd.Math.imin(size, COPY_BUFFER_SIZE - pos);
				if( copySize >= minSize ) {
					copyHead = pos + copySize;
					return pos;
				}
				copySize = hxd.Math.imin(size, copyTail - 1);
				if( copySize >= minSize ) {
					copyHead = copySize;
					return 0;
				}
			} else {
				copySize = hxd.Math.imin(size, copyTail - 1 - pos);
				if( copySize >= minSize ) {
					copyHead = pos + copySize;
					return pos;
				}
			}
			// no room: wait for the oldest submission
			if( copyPending.length == 0 ) {
				submitCopy();
				frame.copyCommandList.reset(frame.copyAllocator, null);
			}
			copyFence.setEvent(copyPending[0].fence, fenceEvent);
			fenceEvent.wait(-1);
		}
	}

	function waitGpu() {
		directQueue.signal(transitionFence, ++transitionFenceValue);
		transitionFence.setEvent(transitionFenceValue, fenceEvent);
		fenceEvent.wait(-1);
	}

	inline function markUsed( t : h3d.mat.Texture ) {
		t.lastFrame = frameCount;
		if( t.t != null ) (t.t : TextureData).lastUseFence = fenceValue + 1;
	}

	override function resize(width:Int, height:Int)  {

		if( width < 1 ) width = 1;
		if( height < 1 ) height = 1;

		if( defaultDepth == null )
			initTextureResources();
		if( currentWidth == width && currentHeight == height )
			return;

		upscaling.beforeResize();

		currentWidth = rtWidth = width;
		currentHeight = rtHeight = height;
		@:privateAccess defaultDepth.width = width;
		@:privateAccess defaultDepth.height = height;

		if( frame != null )
			flushFrame(true);

		waitCopy();
		waitGpu();

		upscaling.releaseResizeResources();

		for( f in frames ) {
			if( f.backBuffer.res != null ) {
				if ( f.backBuffer.targetState != f.backBuffer.state )
					cancelTransition(f.backBuffer);
				f.backBuffer.res.release();
			}
		}

		final depthTexture:TextureData = defaultDepth.t;
		if ( depthTexture.res != null ) {
			#if (gfx_d3d12ma && !console)
			if( depthTexture.managed != null ) {
				managedTextures.remove(depthTexture.managed);
				depthTexture.managed.release();
			} else
			#end
			depthTexture.res.release();
			disposeTextureViews(depthTexture);
		}

		Driver.resize(directQueue, width, height, BUFFER_COUNT, R8G8B8A8_UNORM);

		renderTargetViews.clear();
		depthStenciViews.clear();

		for( i => f in frames ) {
			f.backBuffer.res = Driver.getBackBuffer(i);
			f.backBuffer.res.setName("Backbuffer#"+i);
			f.backBuffer.state = f.backBuffer.targetState = PRESENT;
		}

		var desc = new ResourceDesc();
		var flags = new haxe.EnumFlags();
		desc.dimension = TEXTURE2D;
		desc.width = width;
		desc.height = height;
		desc.depthOrArraySize = 1;
		desc.mipLevels = 1;
		desc.sampleDesc.count = 1;
		desc.format = toDxgiDepthFormat(defaultDepth.format);
		desc.flags.set(ALLOW_DEPTH_STENCIL);
		tmp.heap.type = DEFAULT;
		tmp.clearValue.format = desc.format;
		tmp.clearValue.depth = DEFAULT_DEPTH_VALUE;
		@:privateAccess tmp.clearValue.color.g = 0.;
		#if (gfx_d3d12ma && !console)
		depthTexture.res = allocManagedTexture(depthTexture, desc, DEPTH_WRITE, tmp.clearValue);
		#else
		depthTexture.res = Driver.createCommittedResource(tmp.heap, flags, desc, DEPTH_WRITE, tmp.clearValue);
		#end
		if( depthTexture.res == null )
			throw "Failed to allocate default depth buffer";
		depthTexture.res.setName("defaultDepth");
		depthTexture.state = defaultDepth.t.targetState = DEPTH_WRITE;
		depthTexture.mixedSubresourceStates = false;
		depthTexture.planeCount = hasStencilPlane(defaultDepth.format) ? 2 : 1;

		beginFrame();

		upscaling.afterResize();
	}

	override function begin(frame:Int) {
		upscaling.begin();
	}

	override function isDisposed() {
		return hasDeviceError;
	}

	override function dispose() {
		psoConfigCache?.save();
		upscaling.dispose();
		disposeAllocators();
	}

	function disposeAllocators() {
		if( asyncCopyEvent != null ) {
			asyncCopyEvent.stop();
			asyncCopyEvent = null;
		}
		if( waitingAsyncCopy && !hasDeviceError ) waitCopy();
		releaseAsyncReadbackBuffer();
		waitingAsyncCopy = false;
		asyncReadbackQueue.resize(0);
		currentRequests.resize(0);
		if( frame != null && !hasDeviceError ) {
			flushTransitions();
			flushFrame();
			waitCopy();
			waitGpu();
		}
		#if (gfx_d3d12ma && !console)
		if( gpuAllocator != null ) {
			for( allocation in managedBuffers.keys() )
				allocation.release();
			managedBuffers.clear();
			for( allocation in managedTextures.keys() )
				allocation.release();
			managedTextures.clear();
			for( f in frames ) {
				f.allocationsToRelease.resize(0);
				f.texturesToRelease.resize(0);
			}
			D3D12MemoryAllocator.destroy(gpuAllocator);
			gpuAllocator = null;
			frame = null;
		}
		#end
		if( frames != null ) {
			for( f in frames ) {
				while( f.toRelease.length > 0 )
					f.toRelease.pop().release();
				f.dynamicBufferAlloc?.dispose();
			}
			frames = [];
		}
		if( copyRing != null ) {
			copyRing.unmap(0, null);
			copyRing.release();
			copyRing = null;
			copyRingPtr = null;
		}
		copyPending = [];

		textureAlloc?.dispose();
		textureAlloc = null;
		bufferAlloc?.dispose();
		bufferAlloc = null;
		frame = null;
	}

	override function init( onCreate : Bool -> Void, forceSoftware = false ) {
		contextLost.set(h3d.Engine.getCurrent(), onCreate.bind(true));
		haxe.Timer.delay(onCreate.bind(false), 1);
	}

	override function removeEngine( engine : h3d.Engine ) {
		contextLost.remove(engine);
	}

	override function getDriverName(details:Bool) {
		var desc = Driver.getDeviceName();
		if( details ) {
			var driver = Driver.getDriverVersion();
			desc = getRendererName() + " " + desc + " ("+(driver.high>>16)+"."+(driver.high & 0xFFFF)+"."+(driver.low>>16)+"."+(driver.low&0xFFFF)+")";
		}
		return desc;
	}

	override function getRendererName(includeHardwareVersion:Bool = true) {
		if( !includeHardwareVersion )
			return "Direct3D 12";

		final featureLevel = Driver.getFeatureLevel();

		return featureLevel == 0 ? "Direct3D 12" : 'Direct3D 12 (FL ${featureLevel >>> 12}_${(featureLevel >>> 8) & 0xF})';
	}

	public function forceDeviceError() {
		hasDeviceError = true;
	}

	function cancelTransition( res : ResourceData ) {
		var found = false;
		for (i in 0...tmp.barrierCount) {
			if (tmp.resourcesToTransition[i] == res) {
				tmp.barrierCount -= 1;
				for (j in i...tmp.barrierCount) {
					tmp.resourcesToTransition[j] = tmp.resourcesToTransition[j + 1];
				}
				found = true;
				break;
			}
		}
		if (!found)
			throw "Dx12Resource not found";
		res.targetState = res.state;
	}

	inline function useDirect(res : ResourceData) {
		res.lastDirectUseFence = res.lastUseFence = fenceValue + 1;
		if( res.needsAliasingBarrier ) {
			// Activate before uploads; the direct queue waits for the copy queue.
			frame.copyCommandList.resourceAliasingBarrier(null, res.res);
			frame.copyCommandsPending = true;
			res.needsAliasingBarrier = false;
		}
	}

	function transition( res : ResourceData, to : ResourceState ) {
		useDirect(res);
		if( res.mixedSubresourceStates ) {
			final states = res.subresourceStates;
			flushTransitions();
			var count = 0;
			for( i in 0...states.length )
				if( states[i] != to ) count = queueTextureBarrier(res, i, states[i], to, count);

			submitBarriers(count);
			res.state = res.targetState = to;
			res.mixedSubresourceStates = false;
			return;
		}
		if( res.targetState == to )
			return;

		if ( res.state == to ) {
			cancelTransition(res);
			return;
		}

		// Need one barrier for UAV
		if( tmp.barrierCount >= tmp.maxBarriers - 1) {
			flushTransitions();
			tmp.allocateBarriers(tmp.maxBarriers + 100);
			tmp.resourcesToTransition = new hl.NativeArray<ResourceData>(tmp.maxBarriers);
		}

		// If state is different from targetState, a barrier has already been requested so we just have to update the targetState
		if (res.state == res.targetState)
			tmp.resourcesToTransition[tmp.barrierCount++] = res;
		res.targetState = to;
	}

	function transitionTextureRange(texture : TextureData, to : ResourceState, mip : Int, mipCount : Int,
			layer : Int, layerCount : Int, plane : Int, planeCount : Int) {
		if( mipCount <= 0 || mip < 0 || mip + mipCount > texture.mipCount || layer < 0 || layer + layerCount > texture.arraySize
			|| plane < 0 || plane + planeCount > texture.planeCount )
			throw "D3D12 texture transition is outside the resource range";

		if( mipCount == texture.mipCount && layerCount == texture.arraySize && planeCount == texture.planeCount ) {
			transition(texture, to);
			return;
		}

		useDirect(texture);
		var states = texture.subresourceStates;
		if( !texture.mixedSubresourceStates ) {
			if( texture.targetState == to ) return;
			flushTransitions();
			if( states == null ) {
				states = new hl.NativeArray(texture.mipCount * texture.arraySize * texture.planeCount);
				texture.subresourceStates = states;
			}
			for( i in 0...states.length ) states[i] = texture.state;
			texture.mixedSubresourceStates = true;
		}

		var count = 0;
		for( p in plane...plane + planeCount )
			for( l in layer...layer + layerCount ) {
				final first = texture.subresource(mip, l, p);
				for( i in first...first + mipCount ) {
					final from = states[i];
					if( from == to ) continue;
					if( count == 0 && (tmp.barrierCount != 0 || needUAVBarrier) ) flushTransitions();
					count = queueTextureBarrier(texture, i, from, to, count);
					states[i] = to;
				}
			}
		submitBarriers(count);
	}

	inline function queueTextureBarrier(res : ResourceData, index : Int, from : ResourceState, to : ResourceState, count : Int) {
		final b = tmp.barrierViews[count++];
		b.resource = res.res;
		@:privateAccess b.type = TRANSITION;
		b.stateBefore = from;
		b.stateAfter = to;
		b.subResource = index;
		if( count == tmp.maxBarriers ) {
			submitBarriers(count);
			count = 0;
		}
		return count;
	}

	inline function submitBarriers(count : Int) {
		if( count > 0 ) {
			#if dx12_graph_profile
			renderGraphBarrierCount += count;
			#end
			frame.commandList.resourceBarriers(tmp.barriers, count);
		}
	}

	#if dx12_graph_profile
	public var renderGraphBarrierCount(default, null) = 0;
	public var queueSubmitSeconds(default, null) = 0.;
	public var frameFenceWaitSeconds(default, null) = 0.;
	public var copyQueueWaits(default, null) = 0;
	#end

	function flushTransitions() {
		var totalBarrier = 0;
		if (tmp.barrierCount > 0) {
			for (i in 0...tmp.barrierCount) {
				var res = tmp.resourcesToTransition[i];

				// Dx12Resource has been disposed
				if (res.res == null)
					continue;

				var b = tmp.barrierViews[totalBarrier++];
				b.resource = res.res;
				@:privateAccess b.type = TRANSITION;
				b.stateBefore = res.state;
				b.stateAfter = res.targetState;
				b.subResource = -1;
				res.state = res.targetState;
			}
			tmp.barrierCount = 0;
		}

		if ( needUAVBarrier ) {
			var b = tmp.barrierViews[totalBarrier++];
			b.resource = null;
			@:privateAccess b.type = UAV;
			needUAVBarrier = false;
		}

		submitBarriers(totalBarrier);
	}

	function getDepthViewFromTexture( tex : h3d.mat.Texture, readOnly : Bool ) {
		if ( tex != null && tex.depthBuffer == null ) {
			depthEnabled = false;
			return null;
		}
		if ( tex != null ) {
			var w = tex.depthBuffer.width;
			var h = tex.depthBuffer.height;
			if( w != tex.width || h != tex.height )
				throw "Depth size mismatch";
		}
		return getDepthView(tex == null ? null : tex.depthBuffer, readOnly);
	}

	function getDepthView( depthBuffer : h3d.mat.Texture, readOnly : Bool, layer = 0 ) {
		if ( depthBuffer == null )
			depthBuffer = getDefaultDepthBuffer();
		if( depthBuffer.t == null ) depthBuffer.alloc();
		var depthView = depthStenciViews.alloc(1);
		var viewDesc = tmp.dstStencilViewDesc;
		viewDesc.arraySize = 1;
		viewDesc.mipSlice = 0;
		viewDesc.firstArraySlice = layer;
		viewDesc.format = toDxgiDepthFormat(depthBuffer.format);
		viewDesc.viewDimension = depthBuffer.flags.has(IsArray) || depthBuffer.flags.has(Cube) ? TEXTURE2DARRAY : TEXTURE2D;
		viewDesc.flags = new haxe.EnumFlags();
		if( readOnly ) {
			viewDesc.flags.set(READ_ONLY_DEPTH);
			if( hasStencilPlane(depthBuffer.format) ) viewDesc.flags.set(READ_ONLY_STENCIL);
		}
		final depthTexture:TextureData = depthBuffer.t;
		Driver.createDepthStencilView(depthTexture.res, viewDesc, depthView);
		var depths = tmp.depthStencils;
		depths[0] = depthView;
		depthEnabled = true;
		if( readOnly ) {
			transitionTextureRange(depthTexture, DEPTH_READ | ALL_SHADER_RESOURCE, 0, 1, layer, 1, 0, 1);
			if( depthTexture.planeCount == 2 )
				transitionTextureRange(depthTexture, DEPTH_READ, 0, 1, layer, 1, 1, 1);
		} else {
			transitionTextureRange(depthTexture, DEPTH_WRITE, 0, 1, layer, 1, 0, depthTexture.planeCount);
		}
		return depths;
	}

	override function getDefaultDepthBuffer():h3d.mat.Texture {
		return defaultDepth;
	}

	function initViewport(w,h) {
		if( !viewportDirty && rtWidth == w && rtHeight == h )
			return;
		rtWidth = w;
		rtHeight = h;
		viewportDirty = false;
		tmp.viewport.width = w;
		tmp.viewport.height = h;
		tmp.viewport.maxDepth = 1;
		tmp.rect.top = 0;
		tmp.rect.left = 0;
		tmp.rect.right = w;
		tmp.rect.bottom = h;
		frame.commandList.rsSetScissorRects(1, tmp.rect);
		frame.commandList.rsSetViewports(1, tmp.viewport);
	}

	override function setRenderTarget(tex:Null<h3d.mat.Texture>, layer:Int = 0, mipLevel:Int = 0, depthBinding : h3d.Engine.DepthBinding = ReadWrite) {

		if( tex != null ) {
			if( tex.t == null ) tex.alloc();
			tex.lastFrame = frameCount;
			final texture:TextureData = tex.t;
			transitionTextureRange(texture, RENDER_TARGET, mipLevel - tex.residentMip, 1,
				tex.flags.has(Is3D) ? 0 : layer, 1, 0, 1);
		}

		depthEnabled = depthBinding != NotBound;

		var isArr = tex != null && (tex.flags.has(IsArray) || tex.flags.has(Cube));
		var is3D = tex != null && tex.flags.has(Is3D);
		var desc = null;
		if( tex != null && (layer != 0 || mipLevel != 0 || isArr || is3D || tex.residentMip != 0) ) {
			final texture:TextureData = tex.t;
			desc = tmp.rtvDesc;
			desc.format = texture.format;
			if( isArr ) {
				desc.viewDimension = TEXTURE2DARRAY;
				desc.mipSlice = mipLevel - tex.residentMip;
				desc.firstArraySlice = layer;
				desc.arraySize = 1;
				desc.planeSlice = 0;
			} else if ( is3D ) {
				desc.viewDimension = TEXTURE3D;
				desc.mipSlice = mipLevel - tex.residentMip;
				desc.firstArraySlice = layer;
				desc.arraySize = 1;
				desc.planeSlice = 0;
			} else {
				desc.viewDimension = TEXTURE2D;
				desc.mipSlice = mipLevel - tex.residentMip;
				desc.planeSlice = 0;
			}
		}
		lastRtvDesc = desc;
		defaultTargetViews = false;
		currentColorMip = mipLevel;
		currentTargetLayer = layer;
		currentDepthBinding = depthBinding;
		if (tex != null) {
			final texture:TextureData = tex.t;
			var texView = renderTargetViews.alloc(1);
			Driver.createRenderTargetView(texture.res, desc, texView);
			tmp.renderTargets[0] = texView;
		}
		else {
			tmp.renderTargets[0] = frame.backBufferView;
		}

		if ( tex != null && !tex.flags.has(WasCleared) ) {
			tex.flags.set(WasCleared);
			var clear = tmp.clearColor;
			clear.r = 0;
			clear.g = 0;
			clear.b = 0;
			clear.a = 0;
			flushTransitions();
			frame.commandList.clearRenderTargetView(tmp.renderTargets[0], clear);
		}
		frame.commandList.omSetRenderTargets(1, tmp.renderTargets, true, depthEnabled ? getDepthViewFromTexture(tex, depthBinding == ReadOnly ) : null);

		while( currentRenderTargets.length > 0 ) currentRenderTargets.pop();
		if( tex != null ) currentRenderTargets.push(tex);

		var w = tex == null ? currentWidth : tex.width >> mipLevel;
		var h = tex == null ? currentHeight : tex.height >> mipLevel;
		if( w == 0 ) w = 1;
		if( h == 0 ) h = 1;
		initViewport(w, h);
		var depthBuffer = tex == null ? defaultDepth : tex.depthBuffer;
		if(depthBuffer != null)
			markUsed(depthBuffer);
		pipelineBuilder.setRenderTarget(tex, depthEnabled ? depthBuffer : null);
	}

	static inline function hasStencilPlane(format : hxd.PixelFormat) {
		return format == Depth24 || format == Depth24Stencil8 || format == Depth32Stencil8;
	}

	static function toDxgiDepthFormat( format : hxd.PixelFormat ) {
		switch( format ) {
			case null:
				return cast 0;
			case Depth16:
				return  D16_UNORM;
			case Depth24Stencil8, Depth24:
				return  D24_UNORM_S8_UINT;
			case Depth32:
				return  D32_FLOAT;
			case Depth32Stencil8:
				return  D32_FLOAT_S8X24_UINT;
			default:
				throw "Unsupported depth format "+ format;
		}
	}

	override function setRenderTargets(textures:Array<h3d.mat.Texture>, depthBinding : h3d.Engine.DepthBinding = ReadWrite) {
		while( currentRenderTargets.length > textures.length )
			currentRenderTargets.pop();

		depthEnabled = depthBinding != NotBound;

		lastRtvDesc = null;
		defaultTargetViews = true;
		currentColorMip = currentTargetLayer = 0;
		currentDepthBinding = depthBinding;

		var t0 = textures[0];
		var texViews = renderTargetViews.alloc(textures.length);
		for( i => t in textures ) {
			if ( t.t == null ) {
				t.alloc();
				if ( hasDeviceError ) return;
			}
			t.lastFrame = frameCount;
			final texture:TextureData = t.t;
			var view = texViews.offset(renderTargetViews.stride * i);
			Driver.createRenderTargetView(texture.res, null, view);
			tmp.renderTargets[i] = view;
			currentRenderTargets[i] = t;
			transitionTextureRange(texture, RENDER_TARGET, 0, 1, 0, texture.arraySize, 0, 1);
			if ( !t.flags.has(WasCleared) ) {
				t.flags.set(WasCleared);
				var clear = tmp.clearColor;
				clear.r = 0;
				clear.g = 0;
				clear.b = 0;
				clear.a = 0;
				flushTransitions();
				frame.commandList.clearRenderTargetView(tmp.renderTargets[i], clear);
			}
		}
		frame.commandList.omSetRenderTargets(textures.length, tmp.renderTargets, true, depthEnabled ? getDepthViewFromTexture(t0, depthBinding == ReadOnly) : null);
		initViewport(t0.width, t0.height);

		var depthBuffer = t0 == null ? defaultDepth : t0.depthBuffer;
		if(depthBuffer != null)
			markUsed(depthBuffer);
		pipelineBuilder.setRenderTargets(textures, depthEnabled ? depthBuffer : null);
		currentDepth = depthBuffer;
	}

	override function setDepth(depthBuffer : h3d.mat.Texture, layer = 0) {
		var view = getDepthView(depthBuffer, false, layer);
		currentTargetLayer = layer;
		currentDepthBinding = DepthOnly;
		depthEnabled = true;
		frame.commandList.omSetRenderTargets(0, null, true, view);
		markUsed(depthBuffer);
		while( currentRenderTargets.length > 0 ) currentRenderTargets.pop();

		initViewport(depthBuffer.width, depthBuffer.height);
		pipelineBuilder.setDepth(depthBuffer);
		currentDepth = depthBuffer;
	}

	override function setDepthClamp( enabled : Bool ) {
		useDepthClamp = enabled;
	}

	override function setDepthBias( depthBias : Float, slopeScaledBias : Float ) {
		// Since depthBias is rounded to int in makePipeline, do not register different pipeline config for small float variation.
		pipelineBuilder.setDepthBias(Std.int(depthBias), slopeScaledBias);
	}

	override function setRenderZone(x:Int, y:Int, width:Int, height:Int) {
		if( width < 0 && height < 0 && x == 0 && y == 0 ) {
			tmp.rect.left = 0;
			tmp.rect.top = 0;
			tmp.rect.right = rtWidth;
			tmp.rect.bottom = rtHeight;
		} else {
			tmp.rect.left = x;
			tmp.rect.top = y;
			tmp.rect.right = x + width;
			tmp.rect.bottom = y + height;
		}
		frame.commandList.rsSetScissorRects(1, tmp.rect);
		viewportDirty = true;
	}

	override function captureRenderBuffer( pixels : hxd.Pixels ) {
		var rt = currentRenderTargets[0];
		if( rt == null )
			throw "Can't capture main render buffer in DirectX";
		captureTexPixels(pixels, rt, currentTargetLayer, currentColorMip);
	}

	override function capturePixels(tex:h3d.mat.Texture, layer:Int, mipLevel:Int, ?region:h2d.col.IBounds):hxd.Pixels {
		var pixels : hxd.Pixels;
		var oldRTs = currentRenderTargets.copy();
		final oldDefaultViews = defaultTargetViews;
		final oldMip = currentColorMip;
		final oldLayer = currentTargetLayer;
		final oldBinding = currentDepthBinding;
		final oldDepth = currentDepth;
		if (region != null) {
			if (region.xMax > tex.width) region.xMax = tex.width;
			if (region.yMax > tex.height) region.yMax = tex.height;
			if (region.xMin < 0) region.xMin = 0;
			if (region.yMin < 0) region.yMin = 0;
			var w = region.width >> mipLevel;
			var h = region.height >> mipLevel;
			if( w == 0 ) w = 1;
			if( h == 0 ) h = 1;
			pixels = hxd.Pixels.alloc(w, h, tex.format);
			captureTexPixels(pixels, tex, layer, mipLevel, region.xMin, region.yMin);
		} else {
			var w = tex.width >> mipLevel;
			var h = tex.height >> mipLevel;
			if( w == 0 ) w = 1;
			if( h == 0 ) h = 1;
			pixels = hxd.Pixels.alloc(w, h, tex.format);
			captureTexPixels(pixels, tex, layer, mipLevel);
		}

		// the command list has been reset : restore the render targets, unless one has been disposed
		var restore = oldRTs.length > 0;
		for( rt in oldRTs )
			if( rt.t == null )
				restore = false;
		if( oldBinding == DepthOnly && oldDepth != null && oldDepth.t != null )
			setDepth(oldDepth, oldLayer);
		else if( restore && !oldDefaultViews )
			setRenderTarget(oldRTs[0], oldLayer, oldMip, oldBinding);
		else if( restore )
			setRenderTargets(oldRTs, oldBinding);
		else
			setRenderTarget(null, 0, 0, oldBinding == DepthOnly ? ReadWrite : oldBinding);

		return pixels;
	}

	function captureTexPixels( pixels: hxd.Pixels, tex:h3d.mat.Texture, layer:Int, mipLevel:Int, x : Int = 0, y : Int = 0)  {

		if( pixels.width == 0 || pixels.height == 0 )
			return;

		var totalSize : hl.BytesAccess<Int64> = tmp.copyableInfosBytes;
		var src = tmp.srcTextureLocation;
		final texture:TextureData = tex.t;
		src.res = texture.res;
		src.type = SUBRESOURCE_INDEX;
		if( mipLevel < tex.residentMip ) throw "Mip level " + mipLevel + " is not resident in " + tex;
		src.subResourceIndex = (mipLevel - tex.residentMip) + layer * (tex.mipLevels - tex.residentMip);
		var srcDesc = makeTextureDesc(tex);

		var dst = tmp.dstTextureLocation;
		dst.type = PLACED_FOOTPRINT;
		Driver.getCopyableFootprints(srcDesc, src.subResourceIndex, 1, 0, dst.placedFootprint, null, null, totalSize);

		var tmpBuf = allocGPU(totalSize[0].low, READBACK, COPY_DEST);
		@:privateAccess tmpBuf.setName("Readback_" + (tex.name ?? 'Texture#${tex.id}'));

		var box = new Box();
		box.left = x;
		box.right = x + pixels.width;
		box.top = y;
		box.bottom = y + pixels.height;
		box.back = 1;

		transitionTextureRange(texture, COPY_SOURCE, mipLevel - tex.residentMip, 1, layer, 1, 0, 1);
		flushTransitions();
		dst.res = tmpBuf;
		frame.commandList.copyTextureRegion(dst, 0, 0, 0, src, box);

		flushFrame();
		waitCopy();
		waitGpu();

		var output = tmpBuf.map(0, null);
		var rows = tex.format.match(S3TC(_)) ? (pixels.height + 3) >> 2 : pixels.height;
		var stride = Std.int(hxd.Pixels.calcDataSize(pixels.width, pixels.height, tex.format) / rows);
		var rowStride = dst.placedFootprint.footprint.rowPitch;
		if( rowStride == stride )
			(pixels.bytes:hl.Bytes).blit(pixels.offset, output, 0, stride * rows);
		else {
			for( i in 0...rows )
				(pixels.bytes:hl.Bytes).blit(pixels.offset + i * stride, output, i * rowStride, stride);
		}

		tmpBuf.unmap(0,null);
		tmpBuf.release();

		beginFrame();
	}

	// ---- SHADERS -----

	static var VERTEX_FORMATS = [null,null,R32G32_FLOAT,R32G32B32_FLOAT,R32G32B32A32_FLOAT];

	function getBinaryPayload( code : String, profile ) {
		var bin = code.indexOf("//BIN=");
		if( bin >= 0 ) {
			var end = code.indexOf("#", bin);
			if( end >= 0 )
				return haxe.crypto.Base64.decode(code.substr(bin + 6, end - bin - 6));
		}
		if( shaderCache != null )
			return shaderCache.resolveShaderBinary(code, profile);
		return null;
	}

	static final SHADER_ARGS : Array<String>= [#if shader_debug_info "-Zi", "-Qembed_debug" #end];
	function compileSource( rt : hxsl.RuntimeShader, sh : hxsl.RuntimeShader.RuntimeShaderData, profile, rootStr = "" ) {
		resolveShaderDataCode(sh, rootStr);
		var key = profile;
		for ( arg in SHADER_ARGS )
			key += arg;
		var bytes = getBinaryPayload(sh.code, key);
		if( bytes != null )
			return bytes;
		var miss = shaderCache != null ? hxsl.ShaderMiss.report(rt) : null;
		#if nipa_mt_hxsl_cache
		shaderBinaryMutex.acquire();
		#end
		var tracing = hxd.MintaTrace.enabled();
		bytes = try {
			var bytes = getBinaryPayload(sh.code, key);
			if( bytes == null ) {
				if( tracing ) { hxd.MintaTrace.shaderCompile(); hxd.MintaTrace.begin("nipa.shader", "Shader Compile"); }
				bytes = compiler.compile(sh.code, profile, SHADER_ARGS);
				if( shaderCache != null )
					shaderCache.saveCompiledShader(sh.code, bytes, key);
			}
			bytes;
		} catch( e : Dynamic ) {
			#if nipa_mt_hxsl_cache
			shaderBinaryMutex.release();
			#end
			if( tracing ) hxd.MintaTrace.end("nipa.shader");
			throw "Failed to compile shader:\n" + (miss != null ? miss + "\n" : "") + sh.code + "\n\n" + e;
		}
		if( tracing ) hxd.MintaTrace.end("nipa.shader");
		#if nipa_mt_hxsl_cache
		shaderBinaryMutex.release();
		#end
		return bytes;
	}

	override function getNativeShaderCode( shader : hxsl.RuntimeShader ) {
		inline function compile( sh : hxsl.RuntimeShader.RuntimeShaderData ) {
			return sh.code ?? new hxsl.HlslOut().run(sh.data);
		}
		var vsSource = compile(shader.vertex);
		if( shader.mode == Compute )
			return vsSource;
		var psSource = compile(shader.fragment);
		return vsSource+"\n\n\n\n"+psSource;
	}

	function resolveShaderDataCode( sh : hxsl.RuntimeShader.RuntimeShaderData, rootStr : String ) {
		if( sh.code == null ) {
			var out = new hxsl.HlslOut();
			sh.code = rootStr + out.run(sh.data);
		}
	}

	function stringifyRootSignature( sign : RootSignatureDesc, name : String, params : hl.CArray<RootParameterDescriptorTable>, paramsCount : Int ) : String {
		var s = '#define ${name} "RootFlags(';
		if ( sign.flags.toInt() == 0 )
			s += '0'; // no flags
		else {
			// RootFlags
			for ( f in haxe.EnumTools.getConstructors(RootSignatureFlag) ) {
				if ( !sign.flags.has(haxe.EnumTools.createByName(RootSignatureFlag, f)) )
					continue;
				s += Std.string(f) + '|';
			}
			s = s.substr(0, s.length - 1);
		}
		s += ')",';

		for ( i in 0...paramsCount ) {
			var param = params[i];
			var vis = "SHADER_VISIBILITY_"+switch( param.shaderVisibility ) { case VERTEX: "VERTEX"; case PIXEL: "PIXEL"; default: "ALL"; };
			if ( param.parameterType == CONSTANTS ) {
				var p = unsafeCastTo(param, RootParameterConstants);
				var shaderRegister = p.shaderRegister;
				s += 'RootConstants(num32BitConstants=${p.num32BitValues},b${shaderRegister}, visibility=${vis}),';
			} else {
				try {
					var p = param;
					if( p.descriptorRanges == null ) continue;
					s += 'DescriptorTable(';
					for ( i in 0...p.numDescriptorRanges) {
						var descRange = p.descriptorRanges[i];
						var baseShaderRegister = descRange.baseShaderRegister;
						switch ( descRange.rangeType) {
							case CBV:
								s += 'CBV(b${baseShaderRegister}, numDescriptors = ${descRange.numDescriptors}),';
							case SRV:
								s += 'SRV(t${baseShaderRegister}, numDescriptors = ${descRange.numDescriptors}),';
							case SAMPLER:
								var baseShaderRegister = descRange.baseShaderRegister;
								s += 'Sampler(s${baseShaderRegister}, space=${descRange.registerSpace}, numDescriptors = ${descRange.numDescriptors}),';
							case UAV:
								var reg = descRange.baseShaderRegister;
								s += 'UAV(u${reg}, numDescriptors = ${descRange.numDescriptors}),';
						}
					}
					s += 'visibility = ${vis}),';
				} catch ( e : Dynamic ) {
					continue;
				}
			}
		}

		s += '\n';
		return s;
	}

	inline function unsafeCastTo<T,R>( v : T, c : Class<R> ) : R {
		#if (haxe_ver < 5)
		var arr = new hl.NativeArray<T>(1);
		arr[0] = v;
		return (cast arr : hl.NativeArray<R>)[0];
		#else
		return hl.Api.unsafeCast(v);
		#end
	}

	function computeRootSignature( shader : hxsl.RuntimeShader ) {
		var allocatedParams = 16;
		var params = hl.CArray.alloc(RootParameterDescriptorTable,allocatedParams);
		var paramsCount = 0, regBufCount = 0, regTexCount = 0, regUAVCount = 0, regSamplerCount = 0;
		var ranges = [];
		var globalsParamsCBV = false;
		var vertexParamsCBV = false;
		var fragmentParamsCBV = false;

		function allocDescTable(vis, rangeCount = 1) {
			var p = params[paramsCount++];
			p.parameterType = DESCRIPTOR_TABLE;
			p.numDescriptorRanges = rangeCount;
			var rangeArr = hl.CArray.alloc(DescriptorRange,rangeCount);
			for ( i in 0...rangeCount) {
				var range = rangeArr[i];
				range.offsetInDescriptorsFromTableStart = Driver.getConstant(DESCRIPTOR_RANGE_OFFSET_APPEND);
				ranges.push(range);
			}
			p.descriptorRanges = rangeArr;
			p.shaderVisibility = vis;
			return rangeArr;
		}

		function allocConsts(size,vis,type) {
			var reg = regBufCount++;
			if( size == 0 ) return -1;

			if( type != null ) {
				var pid = paramsCount;
				var r = allocDescTable(vis)[0];
				r.rangeType = type;
				r.numDescriptors = 1;
				r.baseShaderRegister = reg;
				r.registerSpace = 0;
				return pid | 0x100;
			}

			var pid = paramsCount++;
			var p = unsafeCastTo(params[pid], RootParameterConstants);
			p.parameterType = CONSTANTS;
			p.shaderRegister = reg;
			p.shaderVisibility = vis;
			p.num32BitValues = size << 2;
			return pid;
		}


		function allocParams( sh : hxsl.RuntimeShader.RuntimeShaderData ) {
			var vis = switch( sh.kind ) {
			case Vertex: VERTEX;
			case Fragment: PIXEL;
			default: ALL;
			}
			// Reset registers as they can overlap between shaders since we restrict their visibility
			regBufCount = regTexCount = regUAVCount = regSamplerCount = 0;
			var regs = new ShaderRegisters();
			regs.globals = allocConsts(sh.globalsSize, vis, globalsParamsCBV ? CBV : null);
			regs.params = allocConsts(sh.paramsSize, vis, (sh.kind == Fragment ? fragmentParamsCBV : vertexParamsCBV) ? CBV : null);
			regs.buffers = paramsCount;
			if( sh.bufferCount > 0 ) {
				regs.bufferTypes = [];
				regs.bufferStrides = [];
				var uavCount = 0;
				var p = sh.buffers;
				while( p != null ) {
					switch( p.type ) {
						case TBuffer(type,_,kind):
							regs.bufferTypes.push(kind);
							var stride = switch ( kind ) {
								case Uniform, Partial:
									regs.cbvCount++;
									hxsl.Ast.Tools.size(type) << 2;
								case Storage, StoragePartial:
									regs.storageCount++;
									hxsl.Ast.Tools.size(type.match(TInt|TFloat) ? type : TVec(4, VFloat)) << 2;
								case RW, RWPartial:
									uavCount++;
									hxsl.Ast.Tools.size(type.match(TInt|TFloat) ? type : TVec(4, VFloat)) << 2;
								default:
									throw "assert";
							}
							regs.bufferStrides.push(stride);
						default:
							throw "assert";
					}
					p = p.next;
				}

				var rangeCount = 0;
				rangeCount += regs.cbvCount > 0 ? 1 : 0;
				rangeCount += regs.storageCount > 0 ? 1 : 0;
				rangeCount += uavCount > 0 ? 1 : 0;
				var rangArr = allocDescTable(vis, rangeCount);
				var i = 0;
				if ( regs.cbvCount > 0 ) {
					var r = rangArr[i];
					r.rangeType = CBV;
					r.baseShaderRegister = regBufCount;
					r.registerSpace = 0;
					r.numDescriptors = regs.cbvCount;
					regBufCount += regs.cbvCount;
					i++;
				}
				if ( regs.storageCount > 0 ) {
					var r = rangArr[i];
					r.rangeType = SRV;
					r.baseShaderRegister = regTexCount;
					r.registerSpace = 0;
					r.numDescriptors = regs.storageCount;
					regTexCount += regs.storageCount;
					i++;
				}
				if ( uavCount > 0 ) {
					var r = rangArr[i];
					r.rangeType = UAV;
					r.baseShaderRegister = regUAVCount;
					r.registerSpace = 0;
					r.numDescriptors = uavCount;
					regUAVCount += uavCount;
					i++;
				}
			}
			if( sh.texturesCount > 0 ) {
				regs.texturesTypes = [];
				var uavCount = 0;

				var p = sh.data.vars;
				for( v in sh.data.vars ) {
					switch( v.type ) {
					case TArray(t = TSampler(_) | TRWTexture(_), SConst(n)):
						for( i in 0...n )
							regs.texturesTypes.push(t);
						if( t.match(TSampler(_)) )
							regs.texturesCount += n;
						else {
							uavCount += n;
						}
					default:
					}
				}

				regs.textures = paramsCount;
				var rangeCount = 0;
				rangeCount += regs.texturesCount > 0 ? 1 : 0;
				rangeCount += uavCount > 0 ? 1 : 0;
				var rangeArr = allocDescTable(vis, rangeCount);
				var i = 0;
				if( regs.texturesCount > 0 ) {
					var r = rangeArr[i];
					r.rangeType = SRV;
					r.baseShaderRegister = regTexCount;
					r.registerSpace = 0;
					r.numDescriptors = regs.texturesCount;
					regTexCount += regs.texturesCount;
					i++;

					regs.samplers = paramsCount;
					var r = allocDescTable(vis)[0];
					r.rangeType = SAMPLER;
					r.baseShaderRegister = regSamplerCount;
					r.registerSpace = 0;
					r.numDescriptors = regs.texturesCount;
					regSamplerCount += regs.texturesCount;
				}

				if ( uavCount > 0 ) {
					var r = rangeArr[i];
					r.rangeType = UAV;
					r.baseShaderRegister = regUAVCount;
					r.registerSpace = 0;
					r.numDescriptors = uavCount;
					regUAVCount += uavCount;
					i++;
				}
			}
			return regs;
		}

		// Costs in units:
		// Descriptor Tables cost 1 each
		// Root CBVs cost 2 each
		// Root SRVs cost 2 each
		// Root UAVs cost 2 each
		// Root Constants cost 1 per 32-bit value
		function calcSize( sh : hxsl.RuntimeShader.RuntimeShaderData ) {
			var s = (sh.globalsSize + sh.paramsSize) << 2;
			// 1 descriptor table for all textures and 1 descriptor table for all samplers
			s += ( sh.texturesCount > 0 ) ? 2 : 0;
			// 1 descriptor table for all buffers
			s += ( sh.bufferCount > 0 ) ? 1 : 0;
			return s;
		}

		var totalVertex = calcSize(shader.vertex);
		var isCompute = shader.mode == Compute;
		var totalFragment = isCompute ? 0 : calcSize(shader.fragment);
		var total = totalVertex + totalFragment;

		if( total > 64 ) {
			var vertexParamCostGain = 1 - (shader.vertex.paramsSize << 2);
			var fragmentParamCostGain = isCompute ? 0 : 1 - (shader.fragment.paramsSize << 2);

			// Remove the size cost of the root constant and add one descriptor table.
			var withoutVP = total + vertexParamCostGain;
			var withoutFP = total + fragmentParamCostGain;
			if( withoutVP <= 64 || ( withoutFP > 64 && withoutVP > 64 ) ) {
				vertexParamsCBV = true;
				total = withoutVP;
			}
			if( total > 64 && !isCompute ) {
				fragmentParamsCBV = true;
				total = total + fragmentParamCostGain;
			}
			if( total > 64 ) {
				globalsParamsCBV = true;
				var vertexGlobalCostGain = 1 - (shader.vertex.globalsSize << 2);
				var fragmentGlobalCostGain = isCompute ? 0 : 1 - (shader.fragment.globalsSize << 2);
				var withoutGlobal = total + vertexGlobalCostGain + fragmentGlobalCostGain;
				if ( withoutGlobal > 64 )
					throw "Too many params. Should not be possible if every params fall into descriptor table.";
			}
		}

		var regs = [];
		for( s in shader.getShaders() )
			regs.push(allocParams(s));
		if( paramsCount > allocatedParams )
			throw "ASSERT : Too many parameters";

		var sign = new RootSignatureDesc();
		if( shader.mode == Compute ) {
			sign.flags.set(DENY_PIXEL_SHADER_ROOT_ACCESS);
			sign.flags.set(DENY_VERTEX_SHADER_ROOT_ACCESS);
		} else
			sign.flags.set(ALLOW_INPUT_ASSEMBLER_INPUT_LAYOUT);
		if ( shader.hasBindless() ) {
			sign.flags.set(CBV_SRV_UAV_HEAP_DIRECTLY_INDEXED);
			sign.flags.set(SAMPLER_HEAP_DIRECTLY_INDEXED);
		}
		sign.flags.set(DENY_HULL_SHADER_ROOT_ACCESS);
		sign.flags.set(DENY_DOMAIN_SHADER_ROOT_ACCESS);
		sign.flags.set(DENY_GEOMETRY_SHADER_ROOT_ACCESS);
		#if !xbogdk
		sign.flags.set(DENY_AMPLIFICATION_SHADER_ROOT_ACCESS);
		sign.flags.set(DENY_MESH_SHADER_ROOT_ACCESS);
		#end
		sign.numParameters = paramsCount;
		sign.parameters = cast params;

		return { sign : sign, registers : regs, params : params, paramsCount : paramsCount, ranges : ranges };
	}

	function compileShader( shader : hxsl.RuntimeShader, pipelines = true ) : CompiledShader {
		#if nipa_mt_hxsl_cache
		// data is only released once no thread is compiling, as another thread might be compiling the same shader
		compileMutex.acquire();
		var sh = compiledShaders.get(shader.id);
		if( sh != null ) {
			if( compilingCount == 0 )
				releaseShaderData(shader, sh);
			compileMutex.release();
			return sh;
		}
		compilingCount++;
		compileMutex.release();
		var c = try doCompileShader(shader, pipelines) catch( e : haxe.Exception ) {
			endCompile(null, null);
			throw e;
		}
		endCompile(shader, c);
		return c;
		#else
		var c = doCompileShader(shader, pipelines);
		releaseShaderData(shader, c);
		return c;
		#end
	}

	function releaseShaderData( shader : hxsl.RuntimeShader, compiled : CompiledShader ) {
		copyShaderCode(shader, compiled);
		shader.releaseData();
	}

	function copyShaderCode( shader : hxsl.RuntimeShader, compiled : CompiledShader ) {
		var src = compiled.shader;
		if( src == shader )
			return;
		shader.vertex.code ??= src.vertex.code;
		if( shader.fragment != null )
			shader.fragment.code ??= src.fragment.code;
	}

	#if nipa_mt_hxsl_cache
	function endCompile( shader : hxsl.RuntimeShader, compiled : CompiledShader ) {
		compileMutex.acquire();
		compilingCount--;
		if( shader != null ) {
			copyShaderCode(shader, compiled);
			releaseQueue.push(shader);
		}
		if( compilingCount == 0 ) {
			for( s in releaseQueue )
				s.releaseData();
			releaseQueue = [];
		}
		compileMutex.release();
	}
	#end

	function doCompileShader( shader : hxsl.RuntimeShader, pipelines : Bool ) : CompiledShader {
		#if nipa_mt_hxsl_cache
		compileMutex.acquire();
		#end
		var sh = compiledShaders.get(shader.id);
		if( sh != null ) {
			#if nipa_mt_hxsl_cache
			compileMutex.release();
			#end
			return sh;
		}

		if ( shader.hasBindless() && !useSM6_6 ) {
			#if nipa_mt_hxsl_cache
			compileMutex.release();
			#end
			throw "Shader using bindless detected, but Shader Model 6.6 is not used: " + (h3d.impl.driver.Driver.requestedFeatures.has(Bindless) ? "SM6_6 unavailable on this device." : "call h3d.impl.driver.Driver.requestFeature(Bindless) before creating the engine.");
		}
		#if nipa_mt_hxsl_cache
		compileMutex.release();
		#end

		var res = computeRootSignature(shader);

		var c = new CompiledShader();

		var rootStr = stringifyRootSignature(res.sign, "ROOT_SIGNATURE", res.params, res.paramsCount);
		var vs = shader.mode == Compute ? null : compileSource(shader, shader.vertex, useSM6_6 ? "vs_6_6" : "vs_6_1", rootStr);
		var ps = shader.mode == Compute ? null : compileSource(shader, shader.fragment, useSM6_6 ? "ps_6_6" : "ps_6_1", rootStr);
		var cs = shader.mode == Compute ? compileSource(shader, shader.compute, useSM6_6 ? "cs_6_6" : "cs_6_1", rootStr) : null;

		var signSize = 0;
		var signBytes = Driver.serializeRootSignature(res.sign, 1, signSize);
		var sign = new RootSignature(signBytes,signSize);
		c.rootSignature = sign;
		c.shader = shader;

		if( shader.mode == Compute ) {
			c.isCompute = true;
			var desc = new ComputePipelineStateDesc();
			desc.rootSignature = sign;
			desc.cs.shaderBytecode = cs;
			desc.cs.bytecodeLength = cs.length;
			c.computePipeline = Driver.createComputePipelineState(desc);
			c.vertexRegisters = res.registers[0];
			#if nipa_mt_hxsl_cache
			compileMutex.acquire();
			var prev = compiledShaders.get(shader.id);
			if( prev != null ) {
				compileMutex.release();
				return prev;
			}
			#end
			compiledShaders.set(shader.id, c);
			#if nipa_mt_hxsl_cache
			compileMutex.release();
			#end
			return c;
		}

		c.vertexRegisters = res.registers[0];
		c.fragmentRegisters = res.registers[1];

		var inputs = [];
		for( v in shader.vertex.data.vars )
			switch( v.kind ) {
			case Input: inputs.push(v);
			default:
			}

		var inputLayout = hl.CArray.alloc(InputElementDesc, inputs.length);
		var format : Array<hxd.BufferFormat.BufferInput> = [];
		var allNames = new Map();
		var varNames = new Map();
		for ( i => v in inputs)
			hxsl.HlslOut.varName(v, varNames, allNames);
		for( i => v in inputs ) {
			var d = inputLayout[i];
			var perInst = 0;
			if( v.qualifiers != null )
				for( q in v.qualifiers )
					switch( q ) {
					case PerInstance(k): perInst = k;
					default:
					}
			d.semanticName = @:privateAccess hxsl.HlslOut.semanticName(varNames.get(v.id)).toUtf8();
			d.inputSlot = i;
			format.push({ name : v.name, type : hxd.BufferFormat.InputFormat.fromHXSL(v.type) });
			if( perInst > 0 ) {
				d.inputSlotClass = PER_INSTANCE_DATA;
				d.instanceDataStepRate = perInst;
			} else
				d.inputSlotClass = PER_VERTEX_DATA;
		}

		var p = new GraphicsPipelineStateDesc();
		p.rootSignature = sign;
		p.vs.bytecodeLength = vs.length;
		p.vs.shaderBytecode = vs;
		p.ps.bytecodeLength = ps.length;
		p.ps.shaderBytecode = ps;
		p.rasterizerState.fillMode = SOLID;
		p.rasterizerState.cullMode = NONE;
		p.primitiveTopologyType = TRIANGLE;
		p.numRenderTargets = 1;
		p.rtvFormats[0] = R8G8B8A8_UNORM;
		p.dsvFormat = UNKNOWN;
		p.sampleDesc.count = 1;
		p.sampleMask = -1;
		p.inputElementDescs = inputLayout;
		p.numInputElements = inputs.length;

		//Driver.createGraphicsPipelineState(p);

		#if nipa_mt_hxsl_cache
		compileMutex.acquire();
		var prev = compiledShaders.get(shader.id);
		if( prev != null ) {
			compileMutex.release();
			return prev;
		}
		#end
		c.format = hxd.BufferFormat.make(format);
		c.pipeline = p;
		c.inputLayout = inputLayout;
		c.inputCount = inputs.length;

		for( i in 0...inputs.length )
			inputLayout[i].alignedByteOffset = 1; // will trigger error if not set in makePipeline()

		compiledShaders.set(shader.id, c);
		#if nipa_mt_hxsl_cache
		compileMutex.release();
		#end

		if( pipelines )
			resolvePSOConfig(c);

		return c;
	}

	private function resolvePSOConfig( c : CompiledShader ) {
		psoConfigCache?.resolveConfig(c.shader, c.inputCount, function(builder) {
			#if nipa_mt_hxsl_cache
			c.pipelineMutex.acquire();
			#end
			var cache = builder.lookup(c.pipelines, c.inputCount);
			if( cache.pipeline == null ) {
				var p = try makePipeline(c, builder) catch( e : Dynamic ) {
					trace('Skipping invalid PSO config for ${c.shader.signature}: $e');
					null;
				}
				if( p != null ) {
					cache.pipeline = p;
					c.usedPSOConfig = true;
					hxd.System.timeoutTick();
				}
			}
			#if nipa_mt_hxsl_cache
			c.pipelineMutex.release();
			#end
		});

	}

	function disposeResource( r : ResourceData ) {
		#if (gfx_d3d12ma && !console)
		if( Std.isOfType(r, TextureData) && (cast r : TextureData).managed != null ) {
			var texture : TextureData = cast r;
			frame.texturesToRelease.push(texture.managed);
			texture.managed = null;
		} else if( Std.isOfType(r, BufferData) && (cast r : BufferData).managed != null ) {
			var buffer : BufferData = cast r;
			frame.allocationsToRelease.push(buffer.managed);
			buffer.managed = null;
		} else
		#end
		if( r.res != null ) frame.toRelease.push(r.res);
		if( r.memory != null ) frame.placedToFree.push(r);
		r.res = null;
		r.state = r.targetState = PRESENT;
	}

	// ----- BUFFERS

	function allocGPU( size : Int, heapType : bael.d3d12.resource.Resources.HeapType, state, uav=false, ?buffer : BufferData ) {
		var desc = new ResourceDesc();
		var flags = new haxe.EnumFlags();
		flags.set(CREATE_NOT_ZEROED);
		desc.dimension = BUFFER;
		desc.width = size;
		desc.height = 1;
		desc.depthOrArraySize = 1;
		desc.mipLevels = 1;
		desc.sampleDesc.count = 1;
		desc.layout = ROW_MAJOR;
		if( uav ) desc.flags.set(ALLOW_UNORDERED_ACCESS);
		#if (gfx_d3d12ma && !console)
		if( buffer != null ) {
			var result = 0;
			var allocation = D3D12MemoryAllocator.allocate(gpuAllocator, heapType, desc, state, null, result);
			if( allocation == null ) return null;
			buffer.managed = new ManagedBuffer(allocation, buffer);
			managedBuffers.set(buffer.managed, true);
			return D3D12MemoryAllocator.resource(allocation);
		}
		#end
		if( buffer != null && bufferAlloc != null && heapType == DEFAULT && size < BUFFER_HEAP_MAX_ALLOC && size <= BUFFER_HEAP_SIZE ) {
			var resource = bufferAlloc.allocResource(buffer, desc, (size + ResourceAllocator.DEFAULT_ALIGN - 1) & ~(ResourceAllocator.DEFAULT_ALIGN - 1), state);
			if( resource != null ) return resource;
		}
		tmp.heap.type = heapType;
		return Driver.createCommittedResource(tmp.heap, flags, desc, state, null);
	}

	override function allocBuffer( m : h3d.Buffer ) : GPUBuffer {
		var size = m.getMemSize();
		var buf = new BufferData();
		var bufSize = m.flags.has(UniformBuffer) || m.flags.has(ReadWriteBuffer) ? calcCBVSize(size) : size;
		buf.state = buf.targetState = COMMON;
		buf.res = allocGPU(bufSize, DEFAULT, COMMON, m.flags.has(ReadWriteBuffer), buf);
		if( buf.res == null )
			return null;
		#if (gfx_d3d12ma && !console)
		D3D12MemoryAllocator.setName(buf.managed.allocation, 'Buffer#${m.id}');
		#else
		@:privateAccess buf.res.setName('Buffer#${m.id}');
		#end
		if( m.flags.has(UniformBuffer) ) {
			// no view
		} else if( m.flags.has(IndexBuffer) ) {
			var view = new IndexBufferView();
			view.bufferLocation = buf.res.getGpuVirtualAddress();
			view.format = m.format.strideBytes == 4 ? R32_UINT : R16_UINT;
			view.sizeInBytes = size;
			buf.iview = view;
		} else {
			var view = new VertexBufferView();
			view.bufferLocation = buf.res.getGpuVirtualAddress();
			view.sizeInBytes = size;
			view.strideInBytes = m.format.strideBytes;
			buf.view = view;
		}
		buf.size = bufSize;
		return buf;
	}

	override function allocInstanceBuffer(b:InstanceBuffer, bytes:haxe.io.Bytes) {
		var dataSize = b.commandCount * 5 * 4;
		var buf = new BufferData();
		buf.state = buf.targetState = COPY_DEST;
		buf.res = allocGPU(dataSize, DEFAULT, COMMON, false, buf);
		if( buf.res == null ) throw "Failed to allocate instance buffer";
		#if (gfx_d3d12ma && !console)
		D3D12MemoryAllocator.setName(buf.managed.allocation, "InstanceBuffer");
		#else
		buf.res.setName("InstanceBuffer");
		#end
		var alloc = allocDynamicBuffer(bytes, dataSize);
		frame.commandList.copyBufferRegion(buf.res, 0, getRes(alloc), alloc.offset, dataSize);
		b.data = buf;
	}

	inline function getRes( m : MemoryBlock ) : GpuResource {
		return m.page.ref;
	}

	override function uploadInstanceBufferBytes(b : InstanceBuffer, startVertex : Int, vertexCount : Int, buf : haxe.io.Bytes, bufPos : Int ) {
		var strideBytes = 5 * 4;
		updateBuffer(b.data, (buf : hl.Bytes).offset(bufPos), startVertex * strideBytes, vertexCount * strideBytes);
	}

	function disposeBufferViews(b:BufferData) {
		if( b.generation == generation ) b.disposeViews(cpuSrvHeap);
	}

	override function disposeBuffer(v:Buffer) {
		final vbuf:BufferData = v.vbuf;
		disposeResource(vbuf);
		disposeBufferViews(vbuf);
		var handle = vbuf.handle;
		if ( handle != null )
			frame.bufHandlesToRelease.push(handle);
	}

	override function disposeInstanceBuffer(b:InstanceBuffer) {
		disposeResource(b.data);
		disposeBufferViews(b.data);
		b.data = null;
	}

	function updateBuffer( b : ResourceData, bytes : hl.Bytes, startByte : Int, bytesCount : Int ) {
		if( hasDeviceError ) return;
		if( b == null ) throw "Updating buffer which was not allocated";
		if( b.state == COMMON && b.targetState == COMMON && (b.lastDirectUseFence == 0 || b.lastDirectUseFence <= fence.getValue()) ) {
			if( b.needsAliasingBarrier ) {
				frame.copyCommandList.resourceAliasingBarrier(null, b.res);
				b.needsAliasingBarrier = false;
			}
			while( bytesCount > 0 ) {
				var pos = allocCopy(bytesCount, 16, hxd.Math.imin(bytesCount, COPY_BUFFER_SIZE >> 6));
				var size = copySize;
				copyRingPtr.blit(pos, bytes, 0, size);
				frame.copyCommandsPending = true;
				frame.copyCommandList.copyBufferRegion(b.res, startByte, copyRing, pos, size);
				bytes = bytes.offset(size);
				startByte += size;
				bytesCount -= size;
			}
			return;
		}
		var alloc = allocDynamicBuffer(bytes, bytesCount);
		transition(b, COPY_DEST);
		flushTransitions();
		frame.commandList.copyBufferRegion(b.res, startByte, getRes(alloc), alloc.offset, bytesCount);
	}

	override function uploadIndexData(i:Buffer, startIndice:Int, indiceCount:Int, buf:hxd.IndexBuffer, bufPos:Int) {
		var bits = i.format.strideBytes >> 1;
		updateBuffer(i.vbuf, hl.Bytes.getArray(buf.getNative()).offset(bufPos << bits), startIndice << bits, indiceCount << bits);
	}

	override function uploadBufferData(b:Buffer, startVertex:Int, vertexCount:Int, buf:hxd.FloatBuffer, bufPos:Int) {
		var data = hl.Bytes.getArray(buf.getNative()).offset(bufPos<<2);
		updateBuffer(b.vbuf, data, startVertex * b.format.strideBytes, vertexCount * b.format.strideBytes);
	}

	override function uploadBufferBytes(b:Buffer, startVertex:Int, vertexCount:Int, buf:haxe.io.Bytes, bufPos:Int) {
		updateBuffer(b.vbuf, (buf : hl.Bytes).offset(bufPos), startVertex * b.format.strideBytes, vertexCount * b.format.strideBytes);
	}

	override function readBufferBytes(b:Buffer, startVertex:Int, vertexCount:Int, buf:haxe.io.Bytes, bufPos:Int) {
		var stride = b.format.strideBytes;

		var totalSize = vertexCount*stride;

		var tmpBuf = allocGPU(totalSize, READBACK, COPY_DEST);
		tmpBuf.setName("ReadbackBuffer");

		final vbuf:BufferData = b.vbuf;
		transition(vbuf, COPY_SOURCE);
		flushTransitions();

		frame.commandList.copyBufferRegion(tmpBuf, 0, vbuf.res, startVertex*stride, totalSize);

		flushFrame();
		waitGpu();

		var output = tmpBuf.map(0, null);
		(buf : hl.Bytes).blit(bufPos, output, 0, totalSize);
		tmpBuf.release();

		beginFrame();
	}

	function releaseAsyncReadbackBuffer() {
		if( asyncReadbackBuffer == null ) return;
		asyncReadbackBuffer.release();
		asyncReadbackBuffer = null;
		asyncReadbackBufferSize = 0;
		asyncReadbackIdleFrames = 0;
		#if gpu_memory_benchmark
		benchmarkReadbackDestructions++;
		#end
	}

	override function readBufferBytesAsync( b : Buffer, startVertex : Int, vertexCount : Int, buf : haxe.io.Bytes, bufPos : Int, callback : Void -> Void ) {
		var rq = new AsyncReadbackRequest();
		rq.b = b;
		rq.startVertex = startVertex;
		rq.vertexCount = vertexCount;
		rq.buf = buf;
		rq.bufPos = bufPos;
		rq.callback = callback;
		rq.fenceValue = fenceValue + 1;
		asyncReadbackQueue.push(rq);

		if ( asyncCopyEvent == null ) {
			asyncCopyEvent = haxe.MainLoop.add(() -> {
				if ( !waitingAsyncCopy ) {
					if ( asyncReadbackQueue.length > 0 ) {
						var curFence = fence.getValue();
						var totalBatchSize = 0;
						for ( request in asyncReadbackQueue ) {
							if ( request.fenceValue <= curFence ) {
								var stride = request.b.format.strideBytes;
								request.tmpBufOffset = totalBatchSize;
								request.tmpBufSize = request.vertexCount * stride;
								totalBatchSize += request.tmpBufSize;
							}
						}

						if ( (asyncReadbackBuffer == null || asyncReadbackBufferSize < totalBatchSize) && totalBatchSize > 0 ) {
							releaseAsyncReadbackBuffer();
							asyncReadbackBuffer = allocGPU(totalBatchSize, READBACK, COPY_DEST);
							asyncReadbackBuffer.setName("AsyncReadbackBuffer");
							asyncReadbackBufferSize = totalBatchSize;
							#if gpu_memory_benchmark
							benchmarkReadbackCreations++;
							#end
						}

						for ( request in asyncReadbackQueue ) {
							if ( request.fenceValue <= curFence ) {
								var stride = request.b.format.strideBytes;

								final vbuf:BufferData = request.b.vbuf;
								vbuf.targetState = COMMON;
								var barrier = new ResourceBarrier();
								barrier.resource = vbuf.res;
								@:privateAccess barrier.type = TRANSITION;
								barrier.stateBefore = vbuf.state;
								barrier.stateAfter  = vbuf.targetState;
								vbuf.state = vbuf.targetState;
								request.barrier = barrier;

								if( barrier.stateBefore != barrier.stateAfter )
									asyncTransitionCommandList.resourceBarrier(barrier);
								asyncCopyCommandList.copyBufferRegion(asyncReadbackBuffer, request.tmpBufOffset, vbuf.res, request.startVertex * stride, request.tmpBufSize);

								currentRequests.push(request);
							}
						}

						for ( r in currentRequests )
							asyncReadbackQueue.remove(r);

						if ( currentRequests.length > 0 ) {
							asyncTransitionCommandList.close();
							directQueue.executeCommandList(asyncTransitionCommandList);
							directQueue.signal(transitionFence, ++transitionFenceValue);
							copyQueue.wait(transitionFence, transitionFenceValue);

							asyncCopyCommandList.close();
							copyQueue.executeCommandList(asyncCopyCommandList);
							copyQueue.signal(copyFence, ++copyFenceValue);
							directQueue.wait(copyFence, copyFenceValue);

							waitingAsyncCopy = true;
						}
					} else {
						asyncCopyEvent.stop();
						asyncCopyEvent = null;
					}
				} else {
					if ( copyFence.getValue() >= copyFenceValue ) {
						asyncTransitionAllocator.reset();
						asyncTransitionCommandList.reset(asyncTransitionAllocator, null);
						asyncCopyAllocator.reset();
						asyncCopyCommandList.reset(asyncCopyAllocator, null);

						var mappedPtr = asyncReadbackBuffer?.map(0, null);
						for ( request in currentRequests ) {
							@:privateAccess request.buf.b.blit(request.bufPos, mappedPtr, request.tmpBufOffset, request.tmpBufSize);
							request.callback();
						}

						asyncReadbackBuffer?.unmap(0, null);
						currentRequests.resize(0);
						waitingAsyncCopy = false;

						asyncReadbackIdleFrames = 0;
						if( asyncReadbackBufferSize > READBACK_CACHE_SIZE )
							releaseAsyncReadbackBuffer();
					}
				}
			});
		}
	}

	// ------------ TEXTURES -------

	inline function getTextureFormat( t : h3d.mat.Texture ) : DxgiFormat {
		return toDxgiFormat(t.format);
	}

	static function toDxgiFormat( fmt : hxd.PixelFormat ) {
		return switch( fmt ) {
		case RGBA: R8G8B8A8_UNORM;
		case RGBA16F: R16G16B16A16_FLOAT;
		case RGBA32F: R32G32B32A32_FLOAT;
		case R32F: R32_FLOAT;
		case R16F: R16_FLOAT;
		case R8: R8_UNORM;
		case RG8: R8G8_UNORM;
		case RG16F: R16G16_FLOAT;
		case RG32F: R32G32_FLOAT;
		case RGB32F: R32G32B32_FLOAT;
		case RGB10A2: R10G10B10A2_UNORM;
		case RG11B10UF: R11G11B10_FLOAT;
		case SRGB_ALPHA: R8G8B8A8_UNORM_SRGB;
		case R16U: R16_UNORM;
		case RG16U: R16G16_UNORM;
		case RGBA16U: R16G16B16A16_UNORM;
		case S3TC(n):
			switch( n ) {
			case 1: BC1_UNORM;
			case 2: BC2_UNORM;
			case 3: BC3_UNORM;
			case 4: BC4_UNORM;
			case 5: BC5_UNORM;
			case 6: BC6H_UF16;
			case 7: BC7_UNORM;
			default: throw "assert";
			}
		default: throw "Unsupported texture format " + fmt;
		}
	}

	function makeTextureDesc(t:h3d.mat.Texture) {
		var desc = new ResourceDesc();
		desc.dimension = t.flags.has(Is3D) ? TEXTURE3D : TEXTURE2D;
		var r = t.residentMip;
		desc.width = r == 0 ? t.width : hxd.Math.imax(1, t.width >> r);
		desc.height = r == 0 ? t.height : hxd.Math.imax(1, t.height >> r);
		desc.depthOrArraySize = t.layerCount;
		desc.mipLevels = t.mipLevels - r;
		desc.sampleDesc.count = 1;
		desc.format = getTextureFormat(t);
		return desc;
	}

	#if (gfx_d3d12ma && !console)
	@:noCompletion
	public function validateTransientTargetPair(diagnostics = false) {
		var graph = new h3d.impl.RenderGraphAnalysis();
		var ids = [];
		for( i in 0...2 ) {
			var id = graph.register("TransientAliasProbe" + i, FrameTransient, i * 2);
			graph.declare(id, FrameTransient, true, false);
			graph.use(id, i * 2, Clear, "direct");
			graph.use(id, i * 2 + 1, TransferRead, "direct");
			ids.push(id);
		}
		var lifetimes = graph.dump().resources;
		var aliasing = #if gfx_d3d12_transient_aliasing true #else false #end;
		if( !lifetimes[0].aliasingEligible || !lifetimes[1].aliasingEligible || lifetimes[0].lastUse >= lifetimes[1].firstUse )
			throw "Transient pair has no proven disjoint lifetimes";

		var textures : Array<h3d.mat.Texture> = [];
		var bytes : Int64 = 0;
		var barriers = 0;
		try {
			for( i in 0...2 ) {
				var t = new h3d.mat.Texture(64, 64, [Target, NoAlloc], RGBA);
				var td = new TextureData();
				var desc = makeTextureDesc(t);
				desc.flags.set(ALLOW_RENDER_TARGET);
				td.format = desc.format;
				td.color = new h3d.Vector4(i == 0 ? 1 : 0, i == 1 ? 1 : 0, 0, 1);
				td.state = td.targetState = RENDER_TARGET;
				var result = 0;
				var allocation = if( !aliasing )
					D3D12MemoryAllocator.allocate(gpuAllocator, DEFAULT, desc, RENDER_TARGET, null, result);
				else if( i == 0 )
					D3D12MemoryAllocator.allocate_transient(gpuAllocator, desc, RENDER_TARGET, null, result);
				else
					D3D12MemoryAllocator.alias((textures[0].t : TextureData).managed.allocation, desc, RENDER_TARGET, null, result);
				if( allocation == null ) throw "Transient probe allocation failed: " + result;
				td.managed = new ManagedTexture(allocation, td);
				managedTextures.set(td.managed, true);
				td.res = D3D12MemoryAllocator.resource(allocation);
				t.t = td;
				textures.push(t);
				if( i == 0 ) {
					var info = new bael.d3d12.resource.Resources.ResourceAllocationInfo();
					Driver.getResourceAllocationInfo(desc, info);
					bytes = info.sizeInBytes;
				}
			}

			for( i in 0...2 ) {
				var t = textures[i];
				if( aliasing ) {
					flushTransitions();
					frame.commandList.resourceAliasingBarrier(i == 0 ? null : (textures[0].t : TextureData).res, (t.t : TextureData).res);
					barriers++;
				}
				setRenderTarget(t, 0, 0, NotBound);
				clear(new h3d.Vector4(i == 0 ? 1 : 0, i == 1 ? 1 : 0, 0, 1));
				// Synchronous direct-queue readback closes each interval before reuse.
				var pixels = capturePixels(t, 0, 0);
				var matches = true;
				for( y in 0...64 )
					for( x in 0...64 ) {
						var p = pixels.getPixelF(x, y);
						if( p.r != (i == 0 ? 1 : 0) || p.g != (i == 1 ? 1 : 0) || p.b != 0 || p.a != 1 ) matches = false;
					}
				pixels.dispose();
				if( !matches ) throw "Transient probe readback mismatch";
			}
		} catch( error : Dynamic ) {
			setRenderTarget(null);
			for( t in textures ) disposeTexture(t);
			throw error;
		}
		setRenderTarget(null);
		for( t in textures ) disposeTexture(t);
		var peak = aliasing ? bytes : bytes * 2;
		var saved = bytes * 2 - peak;
		if( diagnostics ) trace({ pairs : aliasing ? [{ before : ids[0], after : ids[1], backing : textures[0].id }] : [],
			lifetimes : lifetimes, peakTransientBytes : haxe.Int64.toStr(peak), savedBytes : haxe.Int64.toStr(saved), aliasingBarriers : barriers });
		return { peakTransientBytes : peak, savedBytes : saved, aliasingBarriers : barriers };
	}

	function allocManagedTexture(td:TextureData, desc:ResourceDesc, state:ResourceState, clear:ClearValue):GpuResource {
		var result = 0;
		var allocation = D3D12MemoryAllocator.allocate(gpuAllocator, DEFAULT, desc, state, clear, result);
		if( allocation == null ) return null;

		td.managed = new ManagedTexture(allocation, td);
		managedTextures.set(td.managed, true);
		return D3D12MemoryAllocator.resource(allocation);
	}
	#end

	override function allocTexture(t:h3d.mat.Texture):Texture {

		if( t.format.match(S3TC(_)) && ((t.width >> t.residentMip) & 3 != 0 || (t.height >> t.residentMip) & 3 != 0) )
			throw t+" is compressed "+t.width+"x"+t.height+" but should be a 4x4 multiple";

		var isRT = t.flags.has(Target);

		if( t.width < 1 ) t.width = 1;
		if( t.height < 1 ) t.height = 1;
		var desc = makeTextureDesc(t);
		var td = new TextureData();
		td.format = desc.format;
		td.mipCount = desc.mipLevels;
		td.arraySize = t.flags.has(Is3D) ? 1 : desc.depthOrArraySize;
		tmp.heap.type = DEFAULT;

		var clear = null;
		var flags = new haxe.EnumFlags();
		if( isRT ) {
			var prev:TextureData = t.t;
			var color = prev == null || prev.color == null ? new h3d.Vector4(0,0,0,0) : prev.color; // reuse prev color
			desc.flags.set(ALLOW_RENDER_TARGET);
			clear = tmp.clearValue;
			clear.format = desc.format;
			clear.color.r = color.r;
			clear.color.g = color.g;
			clear.color.b = color.b;
			clear.color.a = color.a;
			td.color = color;
		} else {
			flags.set(CREATE_NOT_ZEROED);
		}
		if( t.flags.has(Writable) )
			desc.flags.set(ALLOW_UNORDERED_ACCESS);

		td.state = td.targetState = isRT ? RENDER_TARGET : COMMON;
		var placedSize = textureAlloc == null || isRT || t.flags.has(Writable) ? -1 : textureAlloc.getAllocSize(t, desc);
		#if (gfx_d3d12ma && !console)
		td.res = allocManagedTexture(td, desc, td.state, clear);
		#else
		if( placedSize > 0 )
			td.res = textureAlloc.allocResource(td, desc, placedSize, td.state);
		else
			td.res = Driver.createCommittedResource(tmp.heap, flags, desc, td.state, clear);
		#end
		if( td.res == null )
			return null;

		#if (gfx_d3d12ma && !console)
		if( td.managed != null )
			D3D12MemoryAllocator.setName(td.managed.allocation, t.name == null ? "Texture#"+t.id : t.name);
		else
		#end
		td.res.setName(t.name == null ? "Texture#"+t.id : t.name);
		t.lastFrame = frameCount;
		t.flags.unset(WasCleared);

		var handles = textureHandles.get(t);
		var prevBits = t.bits;
		var prevTd = t.t;
		t.t = td;
		if ( handles != null ) {
			for ( bits => h in handles ) {
				t.loadBits(bits);
				var srv = getCpuTexView(t);
				var srvIndex = h.handle.low;
				copyDescriptorsSimple(1, bindlessSrvHeap.getCpuAddressAt(srvIndex), srv, CBV_SRV_UAV);
				var sampler = getCpuSampler(t);
				var samplerIndex = h.handle.high;
				copyDescriptorsSimple(1, bindlessSamplerHeap.getCpuAddressAt(samplerIndex), sampler, SAMPLER);
			}
		}
		t.t = prevTd;
		t.loadBits(prevBits);
		if ( handles != null && frame != null )
			flushHeaps();
		return td;
	}

	override function allocDepthBuffer(b:h3d.mat.Texture):Texture {
		var td = new TextureData();
		var desc = new ResourceDesc();
		var flags = new haxe.EnumFlags();
		flags.set(CREATE_NOT_ZEROED);
		desc.dimension = TEXTURE2D;
		desc.width = b.width;
		desc.height = b.height;
		desc.depthOrArraySize = b.layerCount;
		desc.mipLevels = 1;
		desc.sampleDesc.count = 1;
		final viewFormat = toDxgiDepthFormat(b.format);
		desc.format = switch( b.format ) {
		case Depth16: R16_TYPELESS;
		case Depth24, Depth24Stencil8: R24G8_TYPELESS;
		case Depth32: R32_TYPELESS;
		case Depth32Stencil8: R32G8X24_TYPELESS;
		default: throw "Unsupported depth texture format";
		}
		desc.flags.set(ALLOW_DEPTH_STENCIL);
		#if console
		desc.flags = new haxe.EnumFlags<ResourceFlag>( desc.flags.toInt() | 0x00800000 ); // FORCE_TEXTURE_COMPATIBILITY
		#end
		tmp.heap.type = DEFAULT;

		tmp.clearValue.format = viewFormat;
		tmp.clearValue.depth = DEFAULT_DEPTH_VALUE;
		@:privateAccess tmp.clearValue.color.g = 0.;
		td.state = td.targetState = DEPTH_WRITE;
		td.arraySize = desc.depthOrArraySize;
		td.planeCount = hasStencilPlane(b.format) ? 2 : 1;
		#if (gfx_d3d12ma && !console)
		td.res = allocManagedTexture(td, desc, DEPTH_WRITE, tmp.clearValue);
		#else
		td.res = Driver.createCommittedResource(tmp.heap, flags, desc, DEPTH_WRITE, tmp.clearValue);
		#end
		if( td.res == null ) return null;
		return td;
	}

	function disposeTextureViews(t:TextureData) {
		if( t.generation == generation ) t.disposeViews(cpuSrvHeap);
	}

	override function disposeTexture(t:h3d.mat.Texture) {
		final texture:TextureData = t.t;
		#if (gfx_d3d12ma && !console)
		if( texture.managed != null ) {
			if( fence.getValue() >= texture.lastUseFence ) {
				managedTextures.remove(texture.managed);
				texture.managed.release();
			} else
				disposeResource(texture);
		} else
		#end
		if( fence.getValue() >= texture.lastUseFence ) {
			texture.res.release();
			textureAlloc?.freeResource(texture);
		} else {
			disposeResource(texture);
		}
		disposeTextureViews(texture);
		var handles = textureHandles.get(t);
		if( handles != null && t.realloc == null ) {
			for( h in handles ) {
				frame.texHandlesToRelease.push(h.handle.low);
				h.handle = -1;
			}
			textureHandles.remove(t);
		}
		t.t = null;
	}


	override function uploadTextureBitmap(t:h3d.mat.Texture, bmp:hxd.BitmapData, mipLevel:Int, side:Int) {
		var pixels = bmp.getPixels();
		uploadTexturePixels(t, pixels, mipLevel, side);
		pixels.dispose();
	}


	override function uploadTexturePixels(t:h3d.mat.Texture, pixels:hxd.Pixels, mipLevel:Int, side:Int) {
		pixels.convert(t.format);
		if( mipLevel >= t.mipLevels ) throw "Mip level outside texture range : " + mipLevel + " (max = " + (t.mipLevels - 1) + ")";
		if( mipLevel < t.residentMip ) throw "Mip level " + mipLevel + " is not resident in " + t;

		final texture:TextureData = t.t;
		var is3d = t.flags.has(Is3D);
		var mip = mipLevel - t.residentMip;
		var subRes = is3d ? mip : mip + side * (t.mipLevels - t.residentMip);
		var requiredSize : Int64 = texture.res.getRequiredIntermediateSize(subRes, 1);
		if( is3d )
			requiredSize /= t.layerCount;
		if( requiredSize <= 0 || requiredSize > 0x7FFFFFFF )
			throw "D3D12 texture upload exceeds the supported staging range";
		var tmpSize = requiredSize.low;

		var useCopy = !texture.mixedSubresourceStates && texture.state == COMMON && texture.targetState == COMMON
			&& tmpSize <= COPY_BUFFER_SIZE
			&& (texture.lastDirectUseFence == 0 || texture.lastDirectUseFence <= fence.getValue());
		var cmd : CommandList;
		var resource : GpuResource;
		var offset : Int;
		var address : hl.Bytes;
		if( useCopy ) {
			offset = allocCopy(tmpSize, textureAlignment);
			resource = copyRing;
			address = copyRingPtr.offset(offset);
			cmd = frame.copyCommandList;
			frame.copyCommandsPending = true;
		} else {
			transitionTextureRange(texture, COPY_DEST, mip, 1, is3d ? 0 : side, 1, 0, 1);
			flushTransitions();
			var memory = frame.dynamicBufferAlloc.alloc(tmpSize, null, textureAlignment);
			resource = getRes(memory);
			offset = memory.offset;
			address = memory.cpuAddress;
			cmd = frame.commandList;
		}

		if( texture.needsAliasingBarrier ) {
			cmd.resourceAliasingBarrier(null, texture.res);
			texture.needsAliasingBarrier = false;
		}

		var dst = tmp.dstTextureLocation;
		dst.res = texture.res;
		dst.subResourceIndex = subRes;
		dst.type = SUBRESOURCE_INDEX;
		var dstDesc = makeTextureDesc(t);

		var src = tmp.srcTextureLocation;
		src.res = resource;
		src.type = PLACED_FOOTPRINT;

		var numRow : hl.BytesAccess<Int64> = tmp.copyableInfosBytes;
		var rowSizeInBytes : hl.BytesAccess<Int64> = tmp.copyableInfosBytes.offset(8);
		Driver.getCopyableFootprints(dstDesc, subRes, 1, offset, src.placedFootprint, numRow, rowSizeInBytes, null);

		var rowPitch = src.placedFootprint.footprint.rowPitch;
		var data = (pixels.bytes:hl.Bytes).offset(pixels.offset);
		var numRow = numRow[0].low;
		var rowSizeInBytes = rowSizeInBytes[0].low;
		if( rowPitch == rowSizeInBytes ) {
			address.blit(0, data, 0, rowSizeInBytes * numRow);
		} else {
			for( i in 0...numRow )
				address.blit(rowPitch * i, data, rowSizeInBytes * i, rowSizeInBytes);
		}

		src.placedFootprint.footprint.depth = 1;
		cmd.copyTextureRegion(dst, 0, 0, is3d ? side : 0, src, null);

		t.flags.set(WasCleared);
		markUsed(t);
	}

	override function copyTexture(from:h3d.mat.Texture, to:h3d.mat.Texture):Bool {
		if( from == to || from.t == null || from.format != to.format || from.width != to.width
			|| from.height != to.height || from.layerCount != to.layerCount || from.mipLevels != to.mipLevels
			|| from.residentMip != to.residentMip || from.flags.has(Is3D) != to.flags.has(Is3D) )
			return false;
		if( to.t == null ) {
			var prev = from.lastFrame;
			from.preventAutoDispose();
			to.alloc();
			from.restoreLastFrame(prev);
			if( from.t == null ) throw "assert";
			if( to.t == null ) return false;
		}
		from.lastFrame = to.lastFrame = frameCount;
		final fromTexture:TextureData = from.t;
		final toTexture:TextureData = to.t;
		transition( fromTexture, COPY_SOURCE);
		transition( toTexture, COPY_DEST);
		flushTransitions();
		frame.commandList.copyResource(toTexture.res, fromTexture.res);
		to.flags.set(WasCleared);
		for( t in currentRenderTargets )
			if( t == to || t == from ) {
				final texture : TextureData = t.t;
				final layered = lastRtvDesc != null && !t.flags.has(Is3D);
				transitionTextureRange(texture, RENDER_TARGET, defaultTargetViews ? 0 : currentColorMip - t.residentMip, 1,
					layered ? currentTargetLayer : 0, layered ? 1 : texture.arraySize, 0, 1);
			}
		return true;
	}

	override function setResidentMip( t : h3d.mat.Texture, mip : Int ) : Bool {
		var prev:TextureData = t.t;
		var prevMip = t.residentMip;
		var wasCleared = t.flags.has(WasCleared);
		t.residentMip = mip;
		var td = allocTexture(t);
		if( wasCleared ) t.flags.set(WasCleared); // content is kept
		if( td == null ) {
			t.residentMip = prevMip;
			return false;
		}
		// copy the mip levels common to both allocations
		var levels = t.mipLevels;
		var first = mip > prevMip ? mip : prevMip;
		transition(prev, COPY_SOURCE);
		transition(td, COPY_DEST);
		flushTransitions();
		var dst = tmp.dstTextureLocation;
		var src = tmp.srcTextureLocation;
		dst.res = td.res;
		src.res = prev.res;
		dst.type = SUBRESOURCE_INDEX;
		src.type = SUBRESOURCE_INDEX;
		for( layer in 0...td.arraySize )
			for( m in first...levels ) {
				src.subResourceIndex = (m - prevMip) + layer * (levels - prevMip);
				dst.subResourceIndex = (m - mip) + layer * (levels - mip);
				frame.commandList.copyTextureRegion(dst, 0, 0, 0, src, null);
			}
		// return the replacement to a uniform state after the direct-queue copy
		transition(td, COMMON);
		flushTransitions();
		// the previous allocation is used by the copy : always release it later
		disposeResource(prev);
		disposeTextureViews(prev);
		t.t = td;
		markUsed(t);
		return true;
	}

	// ----- PIPELINE UPDATE

	override function uploadShaderBuffers(buffers:h3d.shader.Buffers, which:h3d.shader.Buffers.BufferKind) {
		if( which == Globals ) {
			if( frame.srvHeap.available < 2 )
				flushHeaps(2);
			lastGlobalsShader = currentShader;
			if( currentShader.isCompute )
				lastFragmentGlobalBind = -1;
		}
		uploadBuffers(buffers, buffers.vertex, which, currentShader.shader.vertex, currentShader.vertexRegisters);
		if( !currentShader.isCompute )
			uploadBuffers(buffers, buffers.fragment, which, currentShader.shader.fragment, currentShader.fragmentRegisters);
	}

	function calcCBVSize( dataSize : Int ) {
		// the view must be a mult of 256
		var sz = dataSize & ~0xFF;
		if( sz != dataSize ) sz += 0x100;
		return sz;
	}

	function allocDynamicBuffer( data : hl.Bytes, dataSize : Int ) : MemoryBlock {
		var mem = frame.dynamicBufferAlloc.alloc(dataSize);
		mem.cpuAddress.blit(0, data, 0, dataSize);
		return mem;
	}

	function matchesTextureTable(buf:h3d.shader.Buffers.ShaderBuffers, table:TextureTable, count:Int):Bool {
		if( table.heapGeneration != heapCount )
			return false;

		for( i in 0...count ) {
			var t = buf.tex[i];
			final texture:TextureData = t == null ? null : t.t;
			if( texture == null || table.textures[i] != texture || table.resources[i] != texture.res || table.bits[i] != t.bits
				|| table.residentMips[i] != t.residentMip || table.flags[i] != t.flags.toInt() )
				return false;
		}

		return true;
	}

	inline function toDepthFormat(format : h3d.mat.Data.TextureFormat ) : DxgiFormat {
		var fmt = switch (format) {
			case Depth16:
				R16_UNORM;
			case Depth24, Depth24Stencil8:
				R24_UNORM_X8_TYPELESS;
			case Depth32:
				R32_FLOAT;
			case Depth32Stencil8:
				R32_FLOAT_X8X24_TYPELESS;
			default:
				throw "Unsupported depth format "+ format;
		}
		return fmt;
	}

	inline function getViewMip( t : h3d.mat.Texture ) {
		return t.startingMip > t.residentMip ? t.startingMip - t.residentMip : 0;
	}

	function transitionShaderTexture(t : h3d.mat.Texture, writable : Bool) {
		final texture : TextureData = t.t;
		final mip = getViewMip(t);
		if( writable ) {
			transitionTextureRange(texture, UNORDERED_ACCESS, mip, 1, 0, 1, 0, 1);
			return;
		}

		final depth = t.isDepth();
		final layer = t.slice > 0 ? t.slice - 1 : 0;
		final layers = t.slice > 0 ? 1 : texture.arraySize;
		transitionTextureRange(texture, depth ? DEPTH_READ | ALL_SHADER_RESOURCE : ALL_SHADER_RESOURCE,
			mip, texture.mipCount - mip, layer, layers, 0, 1);
	}

	function fillTexViewDesc( t : h3d.mat.Texture, srvDesc : Dx12ShaderResourceViewDesc ) {
		final texture:TextureData = t.t;
		if(t.slice > 0 ){
			var desc = unsafeCastTo(srvDesc, Tex2DArraySRV);
			desc.format = t.isDepth() ? toDepthFormat(t.format) : texture.format;
			desc.dimension = TEXTURE2DARRAY;
			desc.shader4ComponentMapping = ShaderComponentMapping.DEFAULT;
			desc.mostDetailedMip = getViewMip(t);
			desc.mipLevels = -1;
			desc.firstArraySlice = t.slice - 1;
			desc.arraySize = 1;
			desc.planeSlice = 0;
			desc.resourceMinLODClamp = 0;
		} else if( t.flags.has(Cube) ) {
			var desc = unsafeCastTo(srvDesc, TexCubeSRV);
			desc.format = t.isDepth() ? toDepthFormat(t.format) : texture.format;
			desc.dimension = TEXTURECUBE;
			desc.shader4ComponentMapping = ShaderComponentMapping.DEFAULT;
			desc.mostDetailedMip = getViewMip(t);
			desc.mipLevels = -1;
			desc.resourceMinLODClamp = 0;
		} else if( t.flags.has(IsArray) ) {
			var desc = unsafeCastTo(srvDesc, Tex2DArraySRV);
			desc.format = t.isDepth() ? toDepthFormat(t.format) : texture.format;
			desc.dimension = TEXTURE2DARRAY;
			desc.shader4ComponentMapping = ShaderComponentMapping.DEFAULT;
			desc.mostDetailedMip = getViewMip(t);
			desc.mipLevels = -1;
			desc.firstArraySlice = 0;
			desc.arraySize = t.layerCount;
			desc.planeSlice = 0;
			desc.resourceMinLODClamp = 0;
		} else if ( t.flags.has(Is3D) ) {
			var desc = unsafeCastTo(srvDesc, Tex3DSRV);
			desc.format = texture.format;
			desc.dimension = TEXTURE3D;
			desc.shader4ComponentMapping = ShaderComponentMapping.DEFAULT;
			desc.mostDetailedMip = getViewMip(t);
			desc.mipLevels = -1;
			desc.resourceMinLODClamp = 0;
		} else {
			var desc = unsafeCastTo(srvDesc, Tex2DSRV);
			desc.format = t.isDepth() ? toDepthFormat(t.format) : texture.format;
			desc.dimension = TEXTURE2D;
			desc.shader4ComponentMapping = ShaderComponentMapping.DEFAULT;
			desc.mostDetailedMip = getViewMip(t);
			desc.mipLevels = -1;
			desc.planeSlice = 0;
			desc.resourceMinLODClamp = 0;
		}
	}

	function fillSamplerDesc( t : h3d.mat.Texture, samplerDesc : Dx12SamplerDesc) {
		var desc = samplerDesc;
		desc.comparisonFunc = NEVER;
		desc.maxLod = 1e30;
		desc.filter = switch( [t.filter, t.mipMap] ) {
			case [Nearest, None|Nearest]: MIN_MAG_MIP_POINT;
			case [Nearest, Linear]: MIN_MAG_POINT_MIP_LINEAR;
			case [Linear, None|Nearest]: MIN_MAG_LINEAR_MIP_POINT;
			case [Linear, Linear]: MIN_MAG_MIP_LINEAR;
			case [AnisotropicNearest|AnisotropicLinear,_]: ANISOTROPIC;
		}
		desc.addressU = desc.addressV = desc.addressW = switch( t.wrap ) {
			case Clamp: CLAMP;
			case Repeat: WRAP;
			case Mirror: MIRROR;
		}
		desc.maxAnisotropy = t.anisotropicMaxLevel;
		desc.mipLODBias = t.lodBias;
	}

	function getCpuTexView(t : h3d.mat.Texture) : Address {
		final texture:TextureData = t.t;
		var texBits = getTexBits(t);
		var texViewIdx = texture.getView(texBits);
		if ( texViewIdx >= 0 )
			return cpuSrvHeap.getCpuAddressAt(texViewIdx);

		texViewIdx = cpuSrvHeap.allocIndex();
		fillTexViewDesc(t, tmp.texViewDesc);
		var texView = cpuSrvHeap.getCpuAddressAt(texViewIdx);
		Driver.createShaderResourceView(texture.res, tmp.texViewDesc, texView);
		texture.setView(texBits, texViewIdx);
		return texView;
	}

	function createTexView( t : h3d.mat.Texture, srvAddr : Address) {
		var texView = getCpuTexView(t);
		copyDescriptorsSimple(1, srvAddr, texView, CBV_SRV_UAV);
	}

	function getTexMask() {
		return h3d.mat.Texture.__startingMip_mask | h3d.mat.Texture.slice_mask;
	}

	function getSamplerBits( t : h3d.mat.Texture ) {
		return @:privateAccess t.bits & ~getTexMask();
	}

	function getTexBits( t : h3d.mat.Texture ) {
		var mask = getTexMask();
		return @:privateAccess t.bits & mask;
	}

	function getCpuSampler( t : h3d.mat.Texture ) : Address {
		var samplerBits = getSamplerBits(t);
		var samplerIdx = cpuSamplersIndex.get(samplerBits);
		if ( samplerIdx != null )
			return cpuSamplerHeap.getCpuAddressAt(samplerIdx);

		var sampler = cpuSamplerHeap.alloc(1);
		fillSamplerDesc(t, tmp.samplerDesc);
		Driver.createSampler(tmp.samplerDesc, sampler);
		samplerIdx = cpuSamplerHeap.getIndex(sampler);
		cpuSamplersIndex.set(samplerBits, samplerIdx);
		return sampler;
	}

	function createSampler( t : h3d.mat.Texture, samplerAddr : Address ) {
		var sampler = getCpuSampler(t);
		copyDescriptorsSimple(1, samplerAddr, sampler, SAMPLER);
	}

	function createCBV(vbuf : BufferData, cbvAddr : Address) {
		var desc = tmp.cbvDesc;
		desc.bufferLocation = vbuf.res.getGpuVirtualAddress();
		desc.sizeInBytes = vbuf.size;
		Driver.createConstantBufferView(desc, cbvAddr);
	}

	function createBufferSRV(vbuf : BufferData, stride : Int, srvAddr : Address) {
		var desc = tmp.bufferSRV;
		desc.numElements = Std.int(vbuf.size / stride);
		desc.structureByteStride = stride;
		desc.flags = NONE;
		Driver.createShaderResourceView(vbuf.res, desc, srvAddr);
	}

	function createBufferUAV(vbuf : BufferData, stride : Int, uavAddr : Address) {
		var desc = tmp.uavDesc;
		desc.numElements = Std.int(vbuf.size / stride);
		desc.structureSizeInBytes = stride;
		Driver.createUnorderedAccessView(vbuf.res, null, desc, uavAddr);
	}

	function uploadBuffers( buffers : h3d.shader.Buffers, buf : h3d.shader.Buffers.ShaderBuffers, which:h3d.shader.Buffers.BufferKind, shader : hxsl.RuntimeShader.RuntimeShaderData, regs : ShaderRegisters ) {
		switch( which ) {
		case Params:
			if( shader.paramsSize > 0 ) {
				if( regs.paramsCache.update(buf.params, shader.paramsSize << 2, regs.paramsGeneration != paramsGeneration) ) {
					var data = hl.Bytes.getArray(buf.params.toData());
					var dataSize = shader.paramsSize << 4;
					if( regs.params & 0x100 != 0 ) {
						// update CBV
						var srv = frame.srvHeap.alloc(1);
						var alloc = allocDynamicBuffer(data,dataSize);
						var desc = tmp.cbvDesc;
						desc.bufferLocation = alloc.gpuAddress;
						desc.sizeInBytes = alloc.size;
						Driver.createConstantBufferView(desc, srv);
						if( currentShader.isCompute )
							frame.commandList.setComputeRootDescriptorTable(regs.params & 0xFF, frame.srvHeap.toGPU(srv));
						else
							frame.commandList.setGraphicsRootDescriptorTable(regs.params & 0xFF, frame.srvHeap.toGPU(srv));
					} else if( currentShader.isCompute )
						frame.commandList.setComputeRoot32BitConstants(regs.params, dataSize >> 2, data, 0);
					else
						frame.commandList.setGraphicsRoot32BitConstants(regs.params, dataSize >> 2, data, 0);
					regs.paramsGeneration = paramsGeneration;
				}
				var state = shader.kind == Fragment ? PIXEL_SHADER_RESOURCE : NON_PIXEL_SHADER_RESOURCE;
				for ( i in 0...shader.paramsTexHandleCount ) {
					var handle = buf.texHandles[i];
					final texture:TextureData = handle.texture.t;
					transition(texture, state);
				}
				for ( i in 0...shader.paramsBufHandleCount ) {
					var handle = buf.bufHandles[i];
					final vbuf:BufferData = handle.buffer.vbuf;
					transition(vbuf, state);
				}
			}
		case Globals:
			var isFragment = shader.kind == Fragment;
			var bind = -1;
			if( shader.globalsSize > 0 ) {
				var data = hl.Bytes.getArray(buf.globals.toData());
				var dataSize = shader.globalsSize << 4;
				if( regs.globals & 0x100 != 0 ) {
					// update CBV
					var srv = frame.srvHeap.alloc(1);
					var alloc = allocDynamicBuffer(data,dataSize);
					var desc = isFragment ? tmp.fragmentGlobalDesc : tmp.vertexGlobalDesc;
					desc.bufferLocation = alloc.gpuAddress;
					desc.sizeInBytes = alloc.size;
					Driver.createConstantBufferView(desc, srv);
					bind = regs.globals & 0xFF;
					if( currentShader.isCompute )
						frame.commandList.setComputeRootDescriptorTable(bind, frame.srvHeap.toGPU(srv));
					else
						frame.commandList.setGraphicsRootDescriptorTable(bind, frame.srvHeap.toGPU(srv));
				} else if( currentShader.isCompute )
					frame.commandList.setComputeRoot32BitConstants(regs.globals, dataSize >> 2, data, 0);
				else
					frame.commandList.setGraphicsRoot32BitConstants(regs.globals, dataSize >> 2, data, 0);
				var state = isFragment ? PIXEL_SHADER_RESOURCE : NON_PIXEL_SHADER_RESOURCE;
				var startIdx = shader.paramsTexHandleCount;
				var lastIdx = startIdx + shader.globalsTexHandleCount;
				for ( i in startIdx...lastIdx ) {
					var handle = buf.texHandles[i];
					final texture:TextureData = handle.texture.t;
					transition(texture, state);
				}
				startIdx = shader.paramsBufHandleCount;
				lastIdx = startIdx + shader.globalsBufHandleCount;
				for ( i in startIdx...lastIdx ) {
					var handle = buf.bufHandles[i];
					final vbuf:BufferData = handle.buffer.vbuf;
					transition(vbuf, state);
				}
			}
			if ( isFragment )
				lastFragmentGlobalBind = bind;
			else
				lastVertexGlobalBind = bind;
		case Textures:
			if( shader.texturesCount > 0 ) {
				var table = regs.textureTable;
				var alternate = regs.alternateTextureTable;
				var reuse = matchesTextureTable(buf, table, shader.texturesCount);
				if( !reuse ) {
					reuse = matchesTextureTable(buf, alternate, shader.texturesCount);
					regs.alternateTextureTable = table;
					regs.textureTable = table = alternate;
				}

				if( !reuse ) {
					final tableHeapGeneration = heapCount;
					table.heapGeneration = -1;
					table.srv = frame.srvHeap.alloc(shader.texturesCount);
					table.samplers = frame.samplerHeap.alloc(regs.texturesCount);
					var cacheable = true;
					var textureIndex = 0;
					var uavIndex = regs.texturesCount;
					for( i in 0...shader.texturesCount ) {
						var t = buf.tex[i];
						var pt = regs.texturesTypes[i];
						if( t == null || t.isDisposed() ) {
							cacheable = false;
							switch ( pt ) {
							case TSampler(TCube, false):
								t = h3d.mat.Texture.defaultCubeTexture();
							case TSampler(_, false):
								var color = h3d.mat.Defaults.loadingTextureColor;
								t = h3d.mat.Texture.fromColor(color, (color >>> 24) / 255);
							default:
								t = errorTex;
							}
						}
						if( t != null && t.t == null && t.realloc != null ) {
							var s = currentShader;
							t.alloc();
							t.realloc();
							if( hasDeviceError ) return;
							if( s != currentShader || tableHeapGeneration != heapCount ) {
								// realloc can draw or change descriptor heaps
								currentShader = null;
								selectShader(s.shader);
								uploadShaderBuffers(buffers,Globals);
								uploadShaderBuffers(buffers,Params);
								uploadShaderBuffers(buffers,Textures);
								return;
							}
						}

						markUsed(t);

						switch( pt ) {
						case TRWTexture(dim,arr,chans):
							var tdim : hxsl.Ast.TexDimension = t.flags.has(Cube) ? TCube : dim;
							var fmt;
							if( (arr != t.flags.has(IsArray)) || dim != tdim )
								throw "Texture format does not match: "+t+"["+t.format+"] should be "+hxsl.Ast.Tools.toString(pt);
							if( !t.flags.has(Writable) )
								throw "Texture was allocated without Writable flag";
							t.flags.set(WasCleared);
							transitionShaderTexture(t, true);
							var desc = tmp.wtexDesc;
							desc.format = cast getTextureFormat(t);
							desc.viewDimension = switch( [dim,arr] ) {
							case [T1D, false]: TEXTURE1D;
							case [T2D, false]: TEXTURE2D;
							case [T3D, false]: TEXTURE3D;
							case [T1D, true]: TEXTURE1DARRAY;
							case [T2D, true]: TEXTURE2DARRAY;
							default: throw "Unsupported RWTexture "+t;
							}
							desc.mipSlice = getViewMip(t);
							desc.planeSlice = 0;
							if(t.flags.has(Is3D)){
								desc.wSlice = t.get_layerCount();
							}
							if( arr ) {
								desc.firstArraySlice = 0;
								desc.arraySize = 1;
							}
							final texture:TextureData = t.t;
							Driver.createUnorderedAccessView(texture.res, null, desc, table.srv.offset(uavIndex * frame.srvHeap.stride));
							uavIndex++;
						default:
							transitionShaderTexture(t, false);
							createTexView(t, table.srv.offset(textureIndex * frame.srvHeap.stride));
							createSampler(t, table.samplers.offset(textureIndex * frame.samplerHeap.stride));
							textureIndex++;
						}
						final texture:TextureData = t.t;
						table.textures[i] = texture;
						if( table.resources[i] != texture.res ) table.resources[i] = texture.res;
						table.bits[i] = t.bits;
						table.residentMips[i] = t.residentMip;
						table.flags[i] = t.flags.toInt();
					}
					if( cacheable )
						table.heapGeneration = tableHeapGeneration;
				} else {
					for( i in 0...shader.texturesCount ) {
						var t = buf.tex[i];
						if (t == null || t.t == null)
							continue;
						var pt = regs.texturesTypes[i];
						transitionShaderTexture(t, switch( pt ) {
						case TRWTexture(_,_,_): true;
						default: false;
						});
					}
				}

				if( reuse && regs.boundTextureTable == table && regs.textureTableBindingGeneration == paramsGeneration )
					return;

				final srv = frame.srvHeap.toGPU(table.srv);
				if( currentShader.isCompute ) {
					frame.commandList.setComputeRootDescriptorTable(regs.textures, srv);
					if( regs.texturesCount > 0 )
						frame.commandList.setComputeRootDescriptorTable(regs.samplers, frame.samplerHeap.toGPU(table.samplers));
				} else if( regs.texturesCount > 0 )
					frame.commandList.setGraphicsRootDescriptorTables(regs.textures, srv, regs.samplers, frame.samplerHeap.toGPU(table.samplers));
				else
					frame.commandList.setGraphicsRootDescriptorTable(regs.textures, srv);

				regs.boundTextureTable = table;
				regs.textureTableBindingGeneration = paramsGeneration;
			}
		case Buffers:
			if( shader.bufferCount > 0 ) {
				var srv = frame.srvHeap.alloc(shader.bufferCount);
				var cbvIndex = 0;
				var storageIndex = regs.cbvCount;
				var uavIndex = regs.cbvCount + regs.storageCount;
				for( i in 0...shader.bufferCount ) {
					var b = buf.buffers[i];
					var cbv = b.vbuf;
					if ( cbv != null ) {
						switch( regs.bufferTypes[i] ) {
						case Uniform:
							if( cbv.view != null )
								throw "Buffer was allocated without UniformBuffer flag";
							transition(cbv, VERTEX_AND_CONSTANT_BUFFER);
							var cbvAddress = srv.offset(cbvIndex * frame.srvHeap.stride);
							var cViewIndex = cbv.cViewIndex;
							if ( cViewIndex == -1 ) {
								cbv.cViewIndex = cViewIndex = cpuSrvHeap.allocIndex();
								createCBV(cbv, cpuSrvHeap.getCpuAddressAt(cViewIndex));
							}
							copyDescriptorsSimple(1, cbvAddress, cpuSrvHeap.getCpuAddressAt(cViewIndex), CBV_SRV_UAV);
							cbvIndex++;
						case Storage:
							var state = shader.kind == Fragment ? PIXEL_SHADER_RESOURCE : NON_PIXEL_SHADER_RESOURCE;
							transition(cbv, state);
							var srvAddress = srv.offset(storageIndex * frame.srvHeap.stride);
							var stride = regs.bufferStrides[i];
							var sViewIndex = cbv.getSRV(stride);
							if ( sViewIndex == -1 ) {
								sViewIndex = cpuSrvHeap.allocIndex();
								createBufferSRV(cbv, stride, cpuSrvHeap.getCpuAddressAt(sViewIndex));
								cbv.setSRV(stride, sViewIndex);
							}
							copyDescriptorsSimple(1, srvAddress, cpuSrvHeap.getCpuAddressAt(sViewIndex), CBV_SRV_UAV);
							storageIndex++;
						case RW:
							if( !b.flags.has(ReadWriteBuffer) )
								throw "Buffer was allocated without ReadWriteBuffer flag";
							transition(cbv, UNORDERED_ACCESS);
							var uavAddress = srv.offset(uavIndex * frame.srvHeap.stride);
							var stride = regs.bufferStrides[i];
							var uViewIndex = cbv.getUAV(stride);
							if ( uViewIndex == -1 ) {
								uViewIndex = cpuSrvHeap.allocIndex();
								createBufferUAV(cbv, stride, cpuSrvHeap.getCpuAddressAt(uViewIndex));
								cbv.setUAV(stride, uViewIndex);
							}
							copyDescriptorsSimple(1, uavAddress, cpuSrvHeap.getCpuAddressAt(uViewIndex), CBV_SRV_UAV);
							uavIndex++;
						default:
							throw "assert";
						}
					}
				}
				if( currentShader.isCompute )
					frame.commandList.setComputeRootDescriptorTable(regs.buffers, frame.srvHeap.toGPU(srv));
				else
					frame.commandList.setGraphicsRootDescriptorTable(regs.buffers, frame.srvHeap.toGPU(srv));
			}
		}
	}

	override function selectShader( shader : hxsl.RuntimeShader ) {
		var sh = compileShader(shader);
		if( currentShader == sh )
			return false;
		currentShader = sh;
		paramsGeneration++;
		pipelineBuilder.setShader(shader);
		if( sh.isCompute ) {
			frame.commandList.setComputeRootSignature(currentShader.rootSignature);
			if ( currentPipelineState != currentShader.computePipeline ) {
				frame.commandList.setPipelineState(currentShader.computePipeline);
				currentPipelineState = currentShader.computePipeline;
			}
		} else {
			frame.commandList.setGraphicsRootSignature(currentShader.rootSignature);
		}
		return true;
	}

	override function selectMaterial( pass : h3d.mat.Pass ) @:privateAccess {
		var depthClamp = pass.depthClamp;
		pass.depthClamp = depthClamp || useDepthClamp;
		pipelineBuilder.selectMaterial(pass);
		pass.depthClamp = depthClamp;
		currentPass = pass;
		var st = pass.stencil;
		if( st != null && curStencilRef != st.reference ) {
			curStencilRef = st.reference;
			frame.commandList.omSetStencilRef(st.reference);
		}
	}

	override function selectTextureHandles( handles : Array<h3d.mat.TextureHandle> ) {
		for( h in handles ) {
			var t = h.texture;
			if ( h.handle == -1 )
				throw 'Handle of disposed texture $t ${t.format} is still in use';
			if( t != null && t.t == null && t.realloc != null ) {
				var s = currentShader;
				t.alloc();
				t.realloc();
				if( hasDeviceError ) return;
				if( s != currentShader )
					throw "Shader change detected.";
			}
			markUsed(t);
			transition(t.t, PIXEL_SHADER_RESOURCE);
		}
	}

	override function selectBufferHandles( handles : Array<h3d.BufferHandle> ) {
		for ( h in handles ) {
			final vbuf:BufferData = h.buffer.vbuf;
			if ( h.handle == -1 )
				throw "Handle is invalid";
			transition(vbuf, PIXEL_SHADER_RESOURCE);
		}
	}

	override function selectBuffer(buffer:Buffer) {
		final vbuf:BufferData = buffer.vbuf;
		transition(vbuf, VERTEX_AND_CONSTANT_BUFFER);
		if( currentVertex == vbuf && currentVertexFormat == buffer.format && currentVertexShader == currentShader )
			return;

		ensureVertexViews(currentShader.inputCount);
		var views = tmp.vertexViewRefs;
		var bview = vbuf.view;
		var map = buffer.format.resolveMapping(currentShader.format);
		for( i in 0...currentShader.inputCount ) {
			var v = views[i];
			var inf = map[i];
			v.bufferLocation = bview.bufferLocation;
			v.sizeInBytes = bview.sizeInBytes;
			v.strideInBytes = bview.strideInBytes;
			pipelineBuilder.setBuffer(i, inf, v.strideInBytes);
		}
		frame.commandList.iaSetVertexBuffers(0, currentShader.inputCount, views[0]);
		currentVertex = vbuf;
		currentVertexFormat = buffer.format;
		currentVertexShader = currentShader;
	}

	override function selectMultiBuffers(formats:hxd.BufferFormat.MultiFormat,buffers:Array<h3d.Buffer>) {
		var map = formats.resolveMapping(currentShader.format);
		ensureVertexViews(map.length);
		var views = tmp.vertexViewRefs;
		for( i in 0...map.length ) {
			var v = views[i];
			var inf = map[i];
			final vbuf:BufferData = @:privateAccess buffers[inf.bufferIndex].vbuf;
			var bview = vbuf.view;
			v.bufferLocation = bview.bufferLocation;
			v.sizeInBytes = bview.sizeInBytes;
			v.strideInBytes = bview.strideInBytes;
			transition(vbuf, VERTEX_AND_CONSTANT_BUFFER );
			pipelineBuilder.setBuffer(i, inf, v.strideInBytes);
		}
		frame.commandList.iaSetVertexBuffers(0, map.length, views[0]);
		currentVertex = null;
	}

	inline function ensureVertexViews( count : Int ) {
		if ( count <= tmp.vertexViewCount )
			return;
		tmp.allocateVertexViews(count);
	}

	static var CULL : Array<Dx12CullMode> = [NONE,BACK,FRONT,NONE];
	static var BLEND_OP : Array<Dx12BlendOp> = [ADD,SUBTRACT,REV_SUBTRACT,MIN,MAX];
	static var COMP : Array<Dx12ComparisonFunc> = [ALWAYS, NEVER, EQUAL, NOT_EQUAL, GREATER, GREATER_EQUAL, LESS, LESS_EQUAL];
	static var BLEND : Array<Dx12Blend> = [
		ONE,ZERO,SRC_ALPHA,SRC_COLOR,DEST_ALPHA,DEST_COLOR,INV_SRC_ALPHA,INV_SRC_COLOR,INV_DEST_ALPHA,INV_DEST_COLOR,
		SRC1_COLOR,SRC1_ALPHA,INV_SRC1_COLOR,INV_SRC1_ALPHA,SRC_ALPHA_SAT
	];
	static var BLEND_ALPHA : Array<Dx12Blend> = [
		ONE,ZERO,SRC_ALPHA,SRC_ALPHA,DEST_ALPHA,DEST_ALPHA,INV_SRC_ALPHA,INV_SRC_ALPHA,INV_DEST_ALPHA,INV_DEST_ALPHA,
		SRC1_ALPHA,SRC1_ALPHA,INV_SRC1_ALPHA,INV_SRC1_ALPHA,SRC_ALPHA_SAT,
	];
	static var STENCIL_OP : Array<Dx12StencilOp> = [KEEP, ZERO, REPLACE, INCR_SAT, INCR, DECR_SAT, DECR, INVERT];

	static function makePipeline( shader : CompiledShader, pipelineBuilder : PipelineCache.PipelineBuilder ) {
		var p = shader.pipeline;
		var pass = pipelineBuilder.getCurrentPass();
		var depth = pipelineBuilder.getDepthProps();
		if( pass.wireframe ) pass.culling = None;

		var rtCount = pipelineBuilder.getRenderTargetsCount();
		if( rtCount == 0 ) rtCount = 1;

		p.numRenderTargets = rtCount;

		p.rasterizerState.cullMode = CULL[pass.culling.getIndex()];
		p.rasterizerState.fillMode = pass.wireframe ? WIREFRAME : SOLID;
		p.depthStencilDesc.depthEnable = pass.depthTest != Always;
		p.depthStencilDesc.depthWriteMask = !pass.depthWrite || !pipelineBuilder.getDepthEnabled() ? ZERO : ALL;
		p.depthStencilDesc.depthFunc = COMP[pass.depthTest.getIndex()];
		p.rasterizerState.depthClipEnable = !pass.depthClamp;
		p.rasterizerState.depthBias = Std.int(depth.bias);
		p.rasterizerState.slopeScaledDepthBias = depth.slopeScaledBias;

		var bl = p.blendState;
		for( i in 0...rtCount ) {
			var t = bl.renderTargets[i];

			t.blendEnable = pass.blendSrc != One || pass.blendDst != Zero;
			t.srcBlend = BLEND[pass.blendSrc.getIndex()];
			t.dstBlend = BLEND[pass.blendDst.getIndex()];
			t.srcBlendAlpha = BLEND_ALPHA[pass.blendAlphaSrc.getIndex()];
			t.dstBlendAlpha = BLEND_ALPHA[pass.blendAlphaDst.getIndex()];
			t.blendOp = BLEND_OP[pass.blendOp.getIndex()];
			t.blendOpAlpha = BLEND_OP[pass.blendAlphaOp.getIndex()];
			t.renderTargetWriteMask = pass.colorMask;

			var fmt = pipelineBuilder.getRenderTargetFormat(i);
			p.rtvFormats[i] = fmt == null ? R8G8B8A8_UNORM : toDxgiFormat(fmt);
		}
		p.dsvFormat = toDxgiDepthFormat(depth.format);
		for ( i in rtCount...8 )
			p.rtvFormats[i] = DxgiFormat.UNKNOWN;

		for( i in 0...shader.inputCount ) {
			var d = shader.inputLayout[i];

			var inf = pipelineBuilder.getBufferInput(i);
			d.alignedByteOffset = inf.offset;
			d.format = @:privateAccess switch( [shader.format.inputs[i].type, inf.precision] ) {
			case [DFloat, F32]: R32_FLOAT;
			case [DFloat, F16]: R16_FLOAT;
			case [DFloat, S8]: R8_SNORM;
			case [DFloat, U8]: R8_UNORM;
			case [DVec2, F32]: R32G32_FLOAT;
			case [DVec2, F16]: R16G16_FLOAT;
			case [DVec2, S8]: R8G8_SNORM;
			case [DVec2, U8]: R8G8_UNORM;
			case [DVec3, F32]: R32G32B32_FLOAT;
			case [DVec3, F16]: R16G16B16A16_FLOAT; // padding
			case [DVec3, S8]: R8G8B8A8_SNORM; // padding
			case [DVec3, U8]: R8G8B8A8_UNORM; // padding
			case [DVec4, F32]: R32G32B32A32_FLOAT;
			case [DVec4, F16]: R16G16B16A16_FLOAT;
			case [DVec4, S8]: R8G8B8A8_SNORM;
			case [DVec4, U8]: R8G8B8A8_UNORM;
			case [DBytes4, _]: R8G8B8A8_UINT;
			default: throw "assert";
			};
		}


		var stencil = pass.stencil;
		var st = p.depthStencilDesc;
		st.stencilEnable = stencil != null;
		if( stencil != null ) {
			var front = st.frontFace;
			var back = st.backFace;
			st.stencilReadMask = stencil.readMask;
			st.stencilWriteMask = stencil.writeMask;
			front.stencilFunc = COMP[stencil.frontTest.getIndex()];
			front.stencilPassOp = STENCIL_OP[stencil.frontPass.getIndex()];
			front.stencilFailOp = STENCIL_OP[stencil.frontSTfail.getIndex()];
			front.stencilDepthFailOp = STENCIL_OP[stencil.frontDPfail.getIndex()];
			back.stencilFunc = COMP[stencil.backTest.getIndex()];
			back.stencilPassOp = STENCIL_OP[stencil.backPass.getIndex()];
			back.stencilFailOp = STENCIL_OP[stencil.backSTfail.getIndex()];
			back.stencilDepthFailOp = STENCIL_OP[stencil.backDPfail.getIndex()];
		}

		return Driver.createGraphicsPipelineState(p);
	}

	override function warmupShader( shader : hxsl.RuntimeShader, compile = true, pipelines = true ) {
		if( compile ) {
			compileShader(shader, pipelines);
			return;
		}
		if( !pipelines )
			return;
		#if nipa_mt_hxsl_cache
		compileMutex.acquire();
		var c = compiledShaders.get(shader.id);
		compileMutex.release();
		#else
		var c = compiledShaders.get(shader.id);
		#end
		if( c == null )
			compileShader(shader);
		else
			resolvePSOConfig(c);
	}

	function flushPipeline() : Bool {
		if( !pipelineBuilder.needFlush )
			return true;

		#if nipa_mt_hxsl_cache
		currentShader.pipelineMutex.acquire();
		#end
		var cache = pipelineBuilder.lookup(currentShader.pipelines, currentShader.inputCount);
		if( cache.pipeline == null ) {
			var p = makePipeline(currentShader, pipelineBuilder);
			if( p == null ) {
				h3d.Engine.getCurrent().mem.garbage();
				p = makePipeline(currentShader, pipelineBuilder);
			}
			#if pso_cache_verbose
			var reason = currentShader.usedPSOConfig ? "cache hit but state missing" : "not in cache";
			trace('Pipeline cache miss ($reason): $cache [${currentShader.shader.signature}]\n${currentShader.pipelines.diff(cache)}');
			#end
			if( p == null ) {
				trace('Failed to create pipeline for ${currentShader.shader.signature}');
				#if !js
				hasDeviceError = true;
				#end
				#if nipa_mt_hxsl_cache
				currentShader.pipelineMutex.release();
				#end
				return false;
			}
			cache.pipeline = p;
			psoConfigCache?.addConfig(currentShader.shader, cache);
		}
		#if nipa_mt_hxsl_cache
		currentShader.pipelineMutex.release();
		#end
		if ( currentPipelineState != cache.pipeline ) {
			frame.commandList.setPipelineState(cache.pipeline);
			currentPipelineState = cache.pipeline;
		}
		return true;
	}

	// MARKING

	override function beginEvent( name : String ) {
		#if nipa_debug_events
		frame.commandList.pixBeginEvent(0, @:privateAccess name.bytes);
		#end
	}

	override function endEvent() {
		#if nipa_debug_events
		frame.commandList.pixEndEvent();
		#end
	}

	// QUERIES

	static inline var QUERY_COUNT = 128;

	override function allocQuery( queryKind : QueryKind ) : Query {
		if( queryKind != TimeStamp )
			throw "Not implemented";
		return new QueryData();
	}

	override function deleteQuery( q : Query ) {
		// nothing to do
	}

	override function beginQuery( q : Query ) {
		// nothing
	}

	override function endQuery( q : Query ) {
		var heap = frame.queryHeaps[frame.queryCurrentHeap];
		if( heap == null ) {
			var desc = new QueryHeapDesc();
			desc.type = TIMESTAMP;
			desc.count = QUERY_COUNT;
			heap = Driver.createQueryHeap(desc);
			frame.queryHeaps[frame.queryCurrentHeap] = heap;
			if( frame.queryBuffer != null ) {
				frame.queryBuffer.release();
				frame.queryBuffer = null;
			}
		}
		q.offset = frame.queryHeapOffset++;
		q.heap = frame.queryCurrentHeap;
		frame.commandList.endQuery(heap, TIMESTAMP, q.offset);
		frame.queriesPending.push(q);
		if( frame.queryHeapOffset == QUERY_COUNT ) {
			frame.queryHeapOffset = 0;
			frame.queryCurrentHeap++;
		}
	}

	override function queryResultAvailable( q : Query ) {
		return q.heap < 0;
	}

	override function queryResult( q : Query ) : Float {
		return q.result;
	}

	function beginQueries() {
		if( frame.queryBuffer == null || frame.queriesPending.length == 0 )
			return;
		var ptr : hl.BytesAccess<Int64> = frame.queryBuffer.map(0, null);
		while( true ) {
			var q = frame.queriesPending.pop();
			if( q == null ) break;
			if( q.heap >= 0 ) {
				var position = q.heap * QUERY_COUNT + q.offset;
				var v = ptr[position];
				q.result = ((v / tsFreq).low + (v % tsFreq).low / tsFreq.low) * 1e9;
				q.heap = -1;
			}
		}
		frame.queryBuffer.unmap(0, null);
	}

	function flushQueries() {
		if( frame.queryHeapOffset > 0 )
			frame.queryCurrentHeap++;
		if( frame.queryCurrentHeap == 0 )
			return;
		if( frame.queryBuffer == null ) {
			frame.queryBuffer = allocGPU(frame.queryHeaps.length * QUERY_COUNT * 8, READBACK, COPY_DEST);
			frame.queryBuffer.setName("QueryBuffer");
		}
		var position = 0;
		for( i in 0...frame.queryCurrentHeap ) {
			var count = i < frame.queryCurrentHeap - 1 || frame.queryHeapOffset == 0 ? QUERY_COUNT : frame.queryHeapOffset;
			frame.commandList.resolveQueryData(frame.queryHeaps[i], TIMESTAMP, 0, count, frame.queryBuffer, position);
			position += count * 8;
		}
		frame.queryCurrentHeap = 0;
		frame.queryHeapOffset = 0;
	}

	// --- DRAW etc.

	override function draw( ibuf : Buffer, startIndex : Int, ntriangles : Int ) {
		if( prepareIndexedDraw(ibuf) )
			frame.commandList.drawIndexedInstanced(ntriangles * 3,1,startIndex,0,0);
	}

	override function drawIndexedBatch(ibuf:Buffer, ranges:hl.NativeArray<Int>, count:Int) {
		if( prepareIndexedDraw(ibuf) && !frame.commandList.drawIndexedRanges(ranges, count, ibuf.vertices) )
			throw "Invalid D3D12 indexed draw ranges";
	}

	inline function prepareIndexedDraw(ibuf:Buffer):Bool {
		if ( currentPass.culling == Both || (tmp.rect.right - tmp.rect.left) <= 0 || (tmp.rect.bottom - tmp.rect.top) <= 0 )
			return false;

		if( !flushPipeline() )
			return false;
		final index:BufferData = ibuf.vbuf;
		transition(index, INDEX_BUFFER);
		if( currentIndex != index ) {
			frame.commandList.iaSetIndexBuffer(index.iview);
			currentIndex = index;
		}
		flushTransitions();
		return true;
	}

	override function drawInstanced(ibuf:Buffer, commands:InstanceBuffer) {
		if ( currentPass.culling == Both || (tmp.rect.right - tmp.rect.left) <= 0 || (tmp.rect.bottom - tmp.rect.top) <= 0 )
			return;

		if( !flushPipeline() )
			return;
		final index:BufferData = ibuf.vbuf;
		transition(index, INDEX_BUFFER);
		if( currentIndex != index ) {
			frame.commandList.iaSetIndexBuffer(index.iview);
			currentIndex = index;
		}
		if( commands.data != null ) {
			transition(commands.data, INDIRECT_ARGUMENT);
			if ( commands.countBuffer != null )
				transition(commands.countBuffer, INDIRECT_ARGUMENT);
			flushTransitions();
			frame.commandList.executeIndirect(indirectCommand, commands.commandCount, commands.data.res, commands.offset * InstanceBuffer.ELEMENT_SIZE, commands.countBuffer != null ? commands.countBuffer.res : null, commands.countOffset * 4);
		} else {
			flushTransitions();
			frame.commandList.drawIndexedInstanced(commands.indexCount, commands.commandCount, commands.startIndex, 0, 0);
		}
	}

	function flushHeaps(requiredSrv = 0, requiredSamplers = 0) {
		if( bindlessSamplerHeap.size + requiredSamplers > 2048 )
			throw new h3d.impl.DescriptorAllocationError("D3D12 sampler descriptor capacity exhausted", true);

		frame.srvHeapCache.checkSize(bindlessSrvHeap.size + hxd.Math.imax(INITIAL_SRV_COUNT, requiredSrv + 2), frame.toRelease);
		frame.samplerHeapCache.checkSize(hxd.Math.imin(bindlessSamplerHeap.size +
			hxd.Math.imax(INITIAL_SAMPLER_COUNT, requiredSamplers), 2048), frame.toRelease);
		var srv = frame.srvHeapCache.next();
		var sampler = try frame.samplerHeapCache.next() catch( error : Dynamic ) {
			frame.srvHeapCache.releaseUnused();
			throw error;
		};
		frame.srvHeap = srv;
		frame.samplerHeap = sampler;
		paramsGeneration++;
		heapCount++;
		var arr = tmp.descriptors2;
		arr[0] = @:privateAccess frame.srvHeap.heap;
		arr[1] = @:privateAccess frame.samplerHeap.heap;
		frame.commandList.setDescriptorHeaps(arr);

		if ( !bindlessSrvHeap.isEmpty() )
			copyDescriptorsSimple( bindlessSrvHeap.size, frame.srvHeap.address.value, bindlessSrvHeap.address.value, CBV_SRV_UAV );
		if ( !bindlessSamplerHeap.isEmpty() )
			copyDescriptorsSimple( bindlessSamplerHeap.size, frame.samplerHeap.address.value, bindlessSamplerHeap.address.value, SAMPLER );

		@:privateAccess frame.srvHeap.cursor = bindlessSrvHeap.size;
		@:privateAccess frame.samplerHeap.cursor = bindlessSamplerHeap.size;
		#if dx12_descriptor_profile
		frame.srvHeap.peakUsage = hxd.Math.imax(frame.srvHeap.peakUsage, bindlessSrvHeap.size);
		frame.samplerHeap.peakUsage = hxd.Math.imax(frame.samplerHeap.peakUsage, bindlessSamplerHeap.size);
		#end

		if ( currentShader != null ) {
			if ( currentShader.shader.hasBindless() ) {
				if ( currentShader.isCompute )
					frame.commandList.setComputeRootSignature(currentShader.rootSignature);
				else
					frame.commandList.setGraphicsRootSignature(currentShader.rootSignature);
				if ( currentPipelineState != null )
					frame.commandList.setPipelineState(currentPipelineState);
			}

			inline function rebindGlobal(bindSlot, desc) {
				if ( bindSlot >= 0 ) {
					var srv = frame.srvHeap.alloc(1);
					Driver.createConstantBufferView(desc, srv);
					if( currentShader.isCompute )
						frame.commandList.setComputeRootDescriptorTable(bindSlot, frame.srvHeap.toGPU(srv));
					else
						frame.commandList.setGraphicsRootDescriptorTable(bindSlot, frame.srvHeap.toGPU(srv));
				}
			}

			if ( lastGlobalsShader == currentShader ) {
				rebindGlobal(lastVertexGlobalBind, tmp.vertexGlobalDesc);
				rebindGlobal(lastFragmentGlobalBind, tmp.fragmentGlobalDesc);
			}
		}
	}

	override function preflightBatchDescriptors() {
		flushShaderBuffers();
	}

	override function flushShaderBuffers() {
		var srv = 0;
		var samplers = 0;
		if( currentShader != null ) {
			var vertex = currentShader.shader.vertex;
			srv = vertex.texturesCount + vertex.bufferCount + 1;
			samplers = currentShader.vertexRegisters.texturesCount;
			if( !currentShader.isCompute ) {
				var fragment = currentShader.shader.fragment;
				srv += fragment.texturesCount + fragment.bufferCount + 1;
				samplers += currentShader.fragmentRegisters.texturesCount;
			}
		}
		if( frame.srvHeap.available < hxd.Math.imax(128, srv) || frame.samplerHeap.available < hxd.Math.imax(64, samplers) )
			flushHeaps(srv, samplers);
	}

	function flushFrame( onResize : Bool = false ) {
		flushQueries();
		frame.commandList.close();
		#if dx12_graph_profile
		final submitStart = haxe.Timer.stamp();
		#end
		if( frame.copyCommandsPending ) {
			#if dx12_graph_profile
			copyQueueWaits++;
			#end
			submitCopy();
		} else {
			frame.copyCommandList.close();
		}
		if( copyWaitFence != 0 ) {
			directQueue.wait(copyFence, copyWaitFence);
			copyWaitFence = 0;
		}
		directQueue.executeCommandList(frame.commandList);
		#if dx12_graph_profile
		queueSubmitSeconds += haxe.Timer.stamp() - submitStart;
		#end
		currentPipelineState = null;
		currentShader = null;
		Driver.flushMessages();
		psoConfigCache?.save();
		frame.fenceValue = ++fenceValue;
		directQueue.signal(fence, frame.fenceValue);
	}

	override function present() {

		upscaling.beforePresent();
		transition(frame.backBuffer, PRESENT);
		flushTransitions();
		flushFrame();
		upscaling.beforeQueuePresent();
		directQueue.present(hxd.Window.getInstance().presentMode == hxd.PresentMode.Immediate ? 0 : 1);
		upscaling.afterQueuePresent();
		waitForFrame(Driver.getCurrentBackBufferIndex());
		beginFrame();

		if( hasDeviceError ) {
			Sys.println("----------- OnContextLost ----------");
			hasDeviceError = false;
			dispose();
			reset();
			var cur = h3d.Engine.getCurrent();
			for( f in [for( f in contextLost ) f] ) f();
			cur?.setCurrent();
		}

	}

	function waitForFrame( index : Int ) {
		var frame = frames[index];
		if( fence.getValue() < frame.fenceValue ) {
			fence.setEvent(frame.fenceValue, fenceEvent);
			#if dx12_graph_profile
			final stallStart = haxe.Timer.stamp();
			#end
			fenceEvent.wait(-1);
			#if dx12_graph_profile
			frameFenceWaitSeconds += haxe.Timer.stamp() - stallStart;
			#end
		}
	}

	override function computeDispatch( x : Int = 1, y : Int = 1, z : Int = 1, barrier : Bool = true ) {
		flushTransitions();
		frame.commandList.dispatch(x,y,z);
		if( barrier )
			memoryBarrier();
	}

	override function supportsDisjointRenderGraphViews() return true;

	override function renderGraphBarrier() {
		needUAVBarrier = true;
		flushTransitions();
	}

	override function memoryBarrier() {
		needUAVBarrier = true;
	}

	override function getTextureHandle( t : h3d.mat.Texture ) : h3d.mat.TextureHandle {
		var handle : h3d.mat.TextureHandle = null;
		if ( t.t == null && t.realloc != null ) {
			t.alloc();
			t.realloc();
		}
		var handles = textureHandles.get(t);
		if ( handles == null ) {
			handles = [];
			textureHandles.set(t, handles);
		}
		handle = handles.get(t.bits);
		if ( handle == null ) {
			var samplerBits = getSamplerBits(t);
			var samplerIndex = samplerHandles.get(samplerBits);
			if ( samplerIndex == null ) {
			var sampler = getCpuSampler(t);
				samplerIndex = bindlessSamplerHeap.allocIndex();
				samplerHandles.set(samplerBits, samplerIndex);
				copyDescriptorsSimple(1, bindlessSamplerHeap.getCpuAddressAt(samplerIndex), sampler, SAMPLER);
				copyDescriptorsSimple(1, frame.samplerHeap.getCpuAddressAt(samplerIndex), sampler, SAMPLER);
			}
			var srv = getCpuTexView(t);
			var srvIndex = bindlessSrvHeap.allocIndex();
			copyDescriptorsSimple(1, bindlessSrvHeap.getCpuAddressAt(srvIndex), srv, CBV_SRV_UAV);
			copyDescriptorsSimple(1, frame.srvHeap.getCpuAddressAt(srvIndex), srv, CBV_SRV_UAV);
			handle = new h3d.mat.TextureHandle(t, haxe.Int64.make(samplerIndex, srvIndex));
			handles.set(t.bits, handle);
		}
		return handle;
	}

	override function getBufferHandle( b : h3d.Buffer ) : h3d.BufferHandle {
		var vbuf = b.vbuf;
		var handle : h3d.BufferHandle = vbuf.handle;
		if ( handle == null ) {
			var viewIndex = bindlessSrvHeap.allocIndex();
			var srv = bindlessSrvHeap.getCpuAddressAt(viewIndex);
			createBufferSRV(b.vbuf, 4, srv);
			copyDescriptorsSimple(1, frame.srvHeap.getCpuAddressAt(viewIndex), srv, CBV_SRV_UAV);
			vbuf.handle = handle = new h3d.BufferHandle(b, viewIndex);
		}
		return handle;
	}

	override function copyBackBuffer( to : h3d.mat.Texture ) : Bool {
		if( to.t == null )
			return false;
		markUsed(to);
		transition(frame.backBuffer, COPY_SOURCE);
		transitionTextureRange(to.t, COPY_DEST, 0, 1, 0, 1, 0, 1);
		flushTransitions();
		var dst = tmp.dstTextureLocation;
		var src = tmp.srcTextureLocation;
		dst.res = to.t.res;
		src.res = frame.backBuffer.res;
		dst.type = SUBRESOURCE_INDEX;
		src.type = SUBRESOURCE_INDEX;
		dst.subResourceIndex = 0;
		src.subResourceIndex = 0;
		frame.commandList.copyTextureRegion(dst, 0, 0, 0, src, null);
		to.flags.set(WasCleared);
		transition(frame.backBuffer, RENDER_TARGET);
		return true;
	}

	function setSwapChain( sc : SwapChain ) {
		swapChain = sc;
		Driver.setSwapChain(sc);
	}

	function beginExternalCommands() : CommandList {
		flushTransitions();
		return frame.commandList;
	}

	function endExternalCommands() {
		var arr = tmp.descriptors2;
		arr[0] = @:privateAccess frame.srvHeap.heap;
		arr[1] = @:privateAccess frame.samplerHeap.heap;
		frame.commandList.setDescriptorHeaps(arr);
		heapCount++;
		currentShader = null;
		currentPipelineState = null;
	}

	#if (hl_ver >= version("1.16.0"))
	public static function setGpuCrashHandler( cb : (String, haxe.io.Bytes, Bool) -> Void ) {
		var wrapper = function( name : hl.Bytes, bytes : hl.Bytes, size : Int, lastFile : Bool ) {
			try {
				var name = @:privateAccess String.fromUTF8(name);
				var content = haxe.io.Bytes.ofData(new haxe.io.BytesData(bytes, size));
				cb(name, content, lastFile);
			} catch(e) {
				trace("Failed to process gpu crash");
			}
		}
		Driver.setGpuCrashHandler(wrapper);
	}
	#end

}

#end
