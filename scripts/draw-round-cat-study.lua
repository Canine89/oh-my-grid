-- Aseprite-only design study; native 2x2 pixel clusters and editable eyes.
local out=app.params['out']
assert(out and #out>0,'Pass --script-param out=/absolute/new-directory')
assert(not app.fs.isDirectory(out),'Choose a new revision directory')
app.fs.makeAllDirectories(out)
local sprite=Sprite(128,128,ColorMode.RGB)
sprite.layers[1].name='Face and outline'
local face=Image(128,128,ColorMode.RGB)
local ears=Image(128,128,ColorMode.RGB)
local features=Image(128,128,ColorMode.RGB)
local eyes=Image(128,128,ColorMode.RGB)
local gray=app.pixelColor.rgba(130,130,128,255)
local edge=app.pixelColor.rgba(42,42,43,255)
local ink=app.pixelColor.rgba(18,18,20,255)
local pink=app.pixelColor.rgba(207,153,160,255)
local contour={
 {6,29},{7,23},{9,18},{11,13},{13,13},{17,17},{20,21},
 {26,19},{38,19},{44,21},{47,17},{51,13},{53,13},{55,18},
 {57,23},{58,29},{58,36},{56,42},{52,47},{46,50},{39,52},
 {25,52},{18,50},{12,47},{8,42},{6,36}
}
local function pixel(image,x,y,color)
 for oy=0,1 do for ox=0,1 do image:drawPixel(x*2+ox,y*2+oy,color) end end
end
local function rect(image,x,y,w,h,color)
 for yy=y,y+h-1 do for xx=x,x+w-1 do pixel(image,xx,yy,color) end end
end
local mask={}
for y=0,63 do for x=0,31 do
 local inside=false;local j=#contour
 for i,a in ipairs(contour) do
  local b=contour[j]
  if (a[2]>y+0.5)~=(b[2]>y+0.5) and x+0.5<(b[1]-a[1])*(y+0.5-a[2])/(b[2]-a[2])+a[1] then inside=not inside end
  j=i
 end
 if inside then mask[y*64+x]=true;mask[y*64+63-x]=true end
end end
for y=1,62 do for x=1,62 do
 if mask[y*64+x] then pixel(face,x,y,gray)
 else
  local near=false
  for oy=-1,1 do for ox=-1,1 do if mask[(y+oy)*64+x+ox] then near=true end end end
  if near then pixel(face,x,y,edge) end
 end
end end
-- Small inner-ear accents; the ears stay shorter and blunt-tipped.
rect(ears,12,17,2,2,pink)
rect(ears,12,19,4,2,pink)
rect(ears,11,21,6,2,pink)
-- Rounder six-by-seven eyes, with empty space for independent gaze travel.
rect(eyes,21,29,4,1,ink)
rect(eyes,20,30,6,5,ink)
rect(eyes,21,35,4,1,ink)
-- Compact nose and a small double-curved mouth.
rect(features,31,37,1,1,ink)
rect(features,31,38,1,2,ink)
rect(features,30,40,1,1,ink)
rect(features,28,41,2,1,ink)
rect(features,27,39,1,2,ink)
-- Short quiet whiskers instead of thick diagonal cheek markings.
rect(features,13,37,4,1,ink)
rect(features,14,40,3,1,ink)
for _,image in ipairs({ears,eyes,features}) do
 for y=0,127 do for x=0,63 do image:drawPixel(127-x,y,image:getPixel(x,y)) end end
end
sprite:newCel(sprite.layers[1],1,face,Point(0,0))
for _,spec in ipairs({{'Inner ears',ears},{'Nose mouth and whiskers',features},{'Eyes',eyes}}) do
 local layer=sprite:newLayer();layer.name=spec[1]
 sprite:newCel(layer,1,spec[2],Point(0,0))
end
sprite:saveAs(out .. '/CatRound.aseprite')
sprite:saveCopyAs(out .. '/CatRound.png')
-- Native Aseprite comparison: left is shipped v9, right is this design study.
local previous=Sprite{fromFile=app.params['previous']}
local oldImage=Image(128,128,ColorMode.RGB);oldImage:drawSprite(previous,1)
local newImage=Image(128,128,ColorMode.RGB);newImage:drawSprite(sprite,1)
local board=Image(320,160,ColorMode.RGB)
board:clear(app.pixelColor.rgba(245,243,239,255))
board:drawImage(oldImage,Point(16,16));board:drawImage(newImage,Point(176,16))
board:saveAs(out .. '/comparison.png')
previous:close();sprite:close()
