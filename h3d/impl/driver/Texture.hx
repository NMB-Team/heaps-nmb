package h3d.impl.driver;

#if macro
typedef Texture = {};
#elseif (js && dx12)
typedef Texture = h3d.impl.driver.dx12.js.JSDriver.TextureData;
#elseif js
typedef Texture = { t : js.html.webgl.Texture, width : Int, height : Int, internalFmt : Int, pixelFmt : Int, bits : Int, bind : Int #if multidriver, driver : Driver #end };
#elseif (bael && ((gfx_dx11 && (gfx_dx12 || gfx_vulkan || gfx_opengl)) || (gfx_dx12 && (gfx_vulkan || gfx_opengl)) || (gfx_vulkan && gfx_opengl)))
typedef Texture = Dynamic;
#elseif (bael && gfx_vulkan)
typedef Texture = h3d.impl.driver.vulkan.resource.VulkanImage.VulkanTexture;
#elseif (bael && gfx_dx12)
typedef Texture = h3d.impl.driver.dx12.resource.TextureData;
#elseif (bael && gfx_dx11)
typedef Texture = { res : bael.d3d11.resource.Resources.Resource, view : bael.d3d11.descriptor.ResourceViews.ShaderResourceView, ?depthView : bael.d3d11.descriptor.ResourceViews.DepthStencilView, ?readOnlyDepthView : bael.d3d11.descriptor.ResourceViews.DepthStencilView, ?writableStencilView : bael.d3d11.descriptor.ResourceViews.DepthStencilView, rt : Array<bael.d3d11.descriptor.ResourceViews.RenderTargetView>, ?views : Array<bael.d3d11.descriptor.ResourceViews.ShaderResourceView>, ?uavs : Array<bael.d3d11.descriptor.ResourceViews.UnorderedAccessView> };
#elseif bael
typedef Texture = { t : bael.opengl.resource.Textures.Texture, width : Int, height : Int, internalFmt : Int, pixelFmt : Int, bits : Int, bind : Int, ?uploadSizes : Map<Int, { width : Int, height : Int }> #if multidriver, driver : Driver #end };
#elseif usegl
typedef Texture = { t : haxe.GLTypes.Texture, width : Int, height : Int, internalFmt : Int, pixelFmt : Int, bits : Int, bind : Int };
#elseif usesys
typedef Texture = haxe.GraphicsDriver.Texture;
#else
typedef Texture = {};
#end
