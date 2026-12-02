package h3d.impl.driver.dx12.resource;

#if (bael && gfx_dx12)
import bael.d3d12.resource.Resources.GpuResource;
import bael.d3d12.resource.Resources.ResourceState;

class ResourceData {
	public var res : GpuResource;
	public var generation = h3d.impl.driver.dx12.DX12Driver.generation;
	public var lastUseFence : haxe.Int64 = 0;
	public var needsAliasingBarrier = false;
	public var state : ResourceState;
	public var targetState : ResourceState;
	public var lastDirectUseFence : haxe.Int64 = 0;
	public var subresourceStates : hl.NativeArray<ResourceState>;
	public var mixedSubresourceStates = false;

	public function new() {
	}
}
#end
