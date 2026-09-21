local root=assert(app.params['root'], 'Pass --script-param root=/path/to/artwork')
local names={'neutral_to_right','right_to_up-right','up-right_to_left','left_to_neutral'}
local demo=nil
for _,name in ipairs(names) do
 local source=Sprite{fromFile=root..'/motion/'..name..'.aseprite'}
 for i,srcFrame in ipairs(source.frames) do
  if not demo then
   demo=Sprite(128,128,ColorMode.RGB)
   demo.layers[1].name=source.layers[1].name
   demo:newLayer().name=source.layers[2].name
  else
   demo:newEmptyFrame()
  end
  local frame=demo.frames[#demo.frames]
  frame.duration=(i==#source.frames) and 0.28 or 0.04
  for li,layer in ipairs(source.layers) do
   local cel=layer:cel(srcFrame)
   if cel then demo:newCel(demo.layers[li],frame,cel.image,cel.position) end
  end
 end
 source:close()
end
demo:saveAs(root..'/motion-demo.aseprite')
demo:saveCopyAs(root..'/motion-demo.gif')
