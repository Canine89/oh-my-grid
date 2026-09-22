-- Native Aseprite pixel drawing: four toes and one pad, two flat colors.
local out = app.params['out']
assert(out and #out > 0, 'Pass --script-param out=/absolute/new-directory')
assert(not app.fs.isDirectory(out), 'Choose a new artwork revision directory.')
app.fs.makeAllDirectories(out)
local sprite = Sprite(32,32,ColorMode.RGB)
sprite.layers[1].name = 'Outline'
local outline = Image(32,32,ColorMode.RGB)
local pads = Image(32,32,ColorMode.RGB)
local ink = app.pixelColor.rgba(65,49,58,255)
local pink = app.pixelColor.rgba(244,169,189,255)
local mask = {}
local function shape(x,y,rows)
 for dy,span in ipairs(rows) do for dx=span[1],span[2] do
  mask[(y+dy-1)*32+x+dx]=true
 end end
end
-- Each stepped oval is separate, with no surrounding fur or highlights.
shape(4,9,{{1,2},{0,3},{0,3},{0,3},{1,2}})
shape(10,3,{{1,2},{0,3},{0,3},{0,3},{0,3},{1,2}})
shape(18,3,{{1,2},{0,3},{0,3},{0,3},{0,3},{1,2}})
shape(24,9,{{1,2},{0,3},{0,3},{0,3},{1,2}})
shape(8,15,{{6,9},{5,10},{4,11},{3,12},{2,13},{1,14},
 {0,15},{0,15},{0,15},{1,14},{2,13},{3,12}})
for y=1,30 do for x=1,30 do
 if mask[y*32+x] then
  pads:drawPixel(x,y,pink)
 elseif mask[y*32+x-1] or mask[y*32+x+1]
  or mask[(y-1)*32+x] or mask[(y+1)*32+x] then
  outline:drawPixel(x,y,ink)
 end
end end
sprite:newCel(sprite.layers[1],1,outline,Point(0,0))
local layer = sprite:newLayer()
layer.name = 'Pink pads'
sprite:newCel(layer,1,pads,Point(0,0))
sprite:saveAs(out .. '/PawCursor.aseprite')
sprite:saveCopyAs(out .. '/PawCursor.png')
sprite:close()
