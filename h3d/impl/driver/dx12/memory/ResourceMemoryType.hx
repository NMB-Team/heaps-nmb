package h3d.impl.driver.dx12.memory;

#if (bael && gfx_dx12)
import bael.d3d12.internal.D3D12Bindings as Dx12;
import bael.d3d12.resource.Resources.Heap;
import bael.d3d12.resource.Resources.HeapDesc;

import h3d.impl.allocator.MemoryPage;
import h3d.impl.allocator.MemoryType;

class ResourceMemoryType extends MemoryType {
	#if gpu_memory_benchmark
	static var benchmarkHeapCreations = 0;
	static var benchmarkHeapDestructions = 0;
	#end

	var desc : HeapDesc;
	var resourceName : String;

	public function new(buffers = false) {
		resourceName = buffers ? "BufferHeapPage" : "TextureHeapPage";
		desc = new HeapDesc();
		desc.properties.type = DEFAULT;
		desc.alignment = 65536;
		if( buffers )
			desc.flags.set(DENY_NON_RT_DS_TEXTURES);
		else
			desc.flags.set(DENY_BUFFERS);
		desc.flags.set(DENY_RT_DS_TEXTURES);
		desc.flags.set(CREATE_NOT_ZEROED);
	}

	public function alloc(size:Int) {
		desc.sizeInBytes = (size + 65535) & ~65535;
		var heap = Dx12.createHeap(desc);
		if( heap == null )
			return null;
		#if gpu_memory_benchmark
		benchmarkHeapCreations++;
		#end
		heap.setName(resourceName);
		return new MemoryPage(null, 0, desc.sizeInBytes.low, heap);
	}

	public function free(page:MemoryPage) {
		var heap : Heap = page.ref;
		heap.release();
		#if gpu_memory_benchmark
		benchmarkHeapDestructions++;
		#end
	}
}
#end
