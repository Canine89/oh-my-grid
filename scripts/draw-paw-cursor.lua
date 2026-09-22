-- Draw editable cursor artwork with Aseprite's native pixel API.
local out = app.params['out']
assert(out and #out > 0, 'Pass --script-param out=/absolute/new-directory')
assert(not app.fs.isDirectory(out), 'Choose a new artwork revision directory.')
app.fs.makeAllDirectories(out)
local sprite = Sprite(32, 32, ColorMode.RGB)
sprite.layers[1].name = 'Paw · gray fur and outline'
local fur = Image(32, 32, ColorMode.RGB)
local pads = Image(32, 32, ColorMode.RGB)
local ink = app.pixelColor.rgba(24, 22, 27, 255)
local gray = app.pixelColor.rgba(110, 110, 116, 255)
local rim = app.pixelColor.rgba(244, 235, 230, 255)
local pink = app.pixelColor.rgba(242, 157, 178, 255)
local shade = app.pixelColor.rgba(199, 106, 135, 255)
local shine = app.pixelColor.rgba(255, 205, 213, 255)
-- Symmetric, explicitly stepped outline; transparent outside the paw.
local spans = {
 [2]={{11,13},{18,20}}, [3]={{10,14},{17,21}},
 [4]={{9,15},{16,22}}, [5]={{9,22}},
 [6]={{4,6},{9,22},{25,27}}, [7]={{3,7},{9,22},{24,28}},
 [8]={{2,29}}, [9]={{2,29}}, [10]={{2,29}}, [11]={{2,29}},
 [12]={{2,29}}, [13]={{3,28}}, [14]={{4,27}}, [15]={{5,26}},
 [16]={{5,26}}, [17]={{5,26}}, [18]={{4,27}}, [19]={{4,27}},
 [20]={{4,27}}, [21]={{4,27}}, [22]={{4,27}}, [23]={{5,26}},
 [24]={{5,26}}, [25]={{6,25}}, [26]={{7,24}}, [27]={{9,22}},
 [28]={{11,20}},
}
local mask = {}
for y, row in pairs(spans) do for _, span in ipairs(row) do
 for x=span[1],span[2] do mask[y*32+x]=true end
end end
for y=1,29 do for x=1,30 do
 if mask[y*32+x] then
  local edge = not mask[y*32+x-1] or not mask[y*32+x+1]
   or not mask[(y-1)*32+x] or not mask[(y+1)*32+x]
  fur:drawPixel(x,y,edge and ink or gray)
 elseif mask[y*32+x-1] or mask[y*32+x+1]
  or mask[(y-1)*32+x] or mask[(y+1)*32+x] then
  fur:drawPixel(x,y,rim)
 end
end end
local function pad(x, y, rows)
 for dy, span in ipairs(rows) do
  for dx=span[1],span[2] do
   pads:drawPixel(x+dx,y+dy-1,dy==#rows and shade or pink)
  end
 end
 pads:drawPixel(x+rows[2][1],y+1,shine)
end
pad(4,9,{{1,2},{0,3},{0,3},{0,3},{1,2}})
pad(10,5,{{1,2},{0,3},{0,3},{0,3},{0,3},{1,2}})
pad(18,5,{{1,2},{0,3},{0,3},{0,3},{0,3},{1,2}})
pad(24,9,{{1,2},{0,3},{0,3},{0,3},{1,2}})
pad(9,16,{{5,8},{4,9},{3,10},{2,11},{1,12},{0,13},{0,13},{1,12},{2,5},{3,4}})
-- The heel has two soft lobes, mirrored around the center.
for y=24,25 do for x=18,20 do pads:drawPixel(x,y,y==25 and shade or pink) end end
sprite:newCel(sprite.layers[1],1,fur,Point(0,0))
local layer = sprite:newLayer()
layer.name = 'Toe beans · pink pads'
sprite:newCel(layer,1,pads,Point(0,0))
sprite:saveAs(out .. '/PawCursor.aseprite')
sprite:saveCopyAs(out .. '/PawCursor.png')
sprite:close()
