-- Hand-authored inside Aseprite; reference-inspired geometry, no image resampling.
local out = app.params['out']
assert(out and #out > 0, 'Pass --script-param out=/absolute/new-directory')
assert(not app.fs.isDirectory(out), 'Choose a new artwork revision directory.')
app.fs.makeAllDirectories(out)
local sprite = Sprite(32,32,ColorMode.RGB)
sprite.layers[1].name = 'Paw silhouette'
local fur = Image(32,32,ColorMode.RGB)
local pads = Image(32,32,ColorMode.RGB)
local highlights = Image(32,32,ColorMode.RGB)
local ink = app.pixelColor.rgba(48,51,48,255)
local gray = app.pixelColor.rgba(112,115,111,255)
local pink = app.pixelColor.rgba(247,178,186,255)
local light = app.pixelColor.rgba(255,222,221,255)
local function shape(image,x,y,rows,fill)
 local mask = {}
 for dy,spans in ipairs(rows) do for _,span in ipairs(spans) do
  for dx=span[1],span[2] do mask[(y+dy-1)*32+x+dx]=true end
 end end
 for yy=0,31 do for xx=0,31 do
  if mask[yy*32+xx] then
   local edge = not mask[yy*32+xx-1] or not mask[yy*32+xx+1]
    or not mask[(yy-1)*32+xx] or not mask[(yy+1)*32+xx]
   image:drawPixel(xx,yy,edge and ink or fill)
  end
 end end
end
-- Two rounded knuckles, broad side toes, and a short rounded heel.
shape(fur,0,2,{
 {{10,13},{18,21}}, {{9,14},{17,22}}, {{8,23}}, {{7,24}},
 {{7,24}}, {{6,25}}, {{6,25}}, {{4,27}}, {{3,28}}, {{2,29}},
 {{2,29}}, {{2,29}}, {{2,29}}, {{2,29}}, {{3,28}}, {{4,27}},
 {{5,26}}, {{5,26}}, {{5,26}}, {{6,25}}, {{6,25}}, {{7,24}},
 {{8,23}}, {{9,22}}, {{10,21}}, {{11,20}}, {{12,19}},
},gray)
local toe = {{{1,4}},{{0,5}},{{0,5}},{{0,5}},{{0,5}},{{1,4}}}
shape(pads,9,7,toe,pink)
shape(pads,17,7,toe,pink)
shape(pads,4,13,toe,pink)
shape(pads,22,13,toe,pink)
shape(pads,10,15,{
 {{4,7}},{{3,8}},{{3,8}},{{2,9}},{{1,10}},{{0,11}},
 {{0,11}},{{0,11}},{{0,11}},{{1,10}},
},pink)
-- Tiny pale pixels on each pad, as in the supplied reference.
for _,p in ipairs({{10,8},{18,8},{5,14},{23,14},{14,16}}) do
 highlights:drawPixel(p[1],p[2],light)
 highlights:drawPixel(p[1],p[2]+1,light)
end
sprite:newCel(sprite.layers[1],1,fur,Point(0,0))
local layer = sprite:newLayer()
layer.name = 'Outlined pink pads'
sprite:newCel(layer,1,pads,Point(0,0))
layer = sprite:newLayer()
layer.name = 'Pad highlights'
sprite:newCel(layer,1,highlights,Point(0,0))
sprite:saveAs(out .. '/PawCursor.aseprite')
sprite:saveCopyAs(out .. '/PawCursor.png')
sprite:close()
