-- Native Aseprite drawing: redraw each pose from pixel contours, never warp a raster.
local out = app.params['out']
assert(out and #out > 0, 'Pass --script-param out=/absolute/new-directory')
assert(not app.fs.isDirectory(out), 'Choose a new artwork revision directory.')
app.fs.makeAllDirectories(out .. '/frames')
local ink = app.pixelColor.rgba(48,51,48,255)
local gray = app.pixelColor.rgba(112,115,111,255)
local pink = app.pixelColor.rgba(247,178,186,255)
local shade = app.pixelColor.rgba(215,141,153,255)
local light = app.pixelColor.rgba(255,220,221,255)
local contour = {
 {4,24},{6,20},{10,17},{14,17},{16,12},{18,8},{22,4},{27,4},
 {30,7},{33,8},{36,5},{40,4},{45,4},{49,8},{51,12},{52,16},
 {56,19},{60,23},{60,34},{57,38},{54,41},{53,46},{49,51},
 {44,55},{40,58},{24,58},{20,56},{15,52},{11,47},{9,42},{8,39},{4,34}
}
local function round(v) return math.floor(v+0.5) end
local function polygon(image,points,fill,border)
 local mask={}
 for y=0,63 do for x=0,63 do
  local inside=false
  local j=#points
  for i=1,#points do
   local a,b=points[i],points[j]
   if (a[2]>y)~=(b[2]>y) and x<(b[1]-a[1])*(y-a[2])/(b[2]-a[2])+a[1] then inside=not inside end
   j=i
  end
  if inside then mask[y*64+x]=true end
 end end
 for y=0,63 do for x=0,63 do if mask[y*64+x] then
  local edge=false
  for d=1,border do
   if not mask[y*64+x-d] or not mask[y*64+x+d]
    or not mask[(y-d)*64+x] or not mask[(y+d)*64+x] then edge=true end
  end
  image:drawPixel(x,y,edge and ink or fill)
 end end end
 return mask
end
local toe={{3,0},{8,0},{11,3},{11,8},{9,11},{3,12},{0,9},{0,4}}
local pad={{8,0},{13,0},{16,3},{17,6},{21,10},{22,15},{20,18},{2,18},{0,15},{0,10},{4,6},{5,3}}
-- Ten distinct grip poses; the cycle uses them in both directions.
local amounts={0,0.10,0.22,0.35,0.48,0.61,0.73,0.84,0.93,1}
local sprite=Sprite(64,64,ColorMode.RGB)
sprite.layers[1].name='Fur silhouette'
local padLayer=sprite:newLayer();padLayer.name='Inset toe beans'
local highlightLayer=sprite:newLayer();highlightLayer.name='Small soft highlights'
local function drawPose(t)
 local fur=Image(64,64,ColorMode.RGB)
 local pads=Image(64,64,ColorMode.RGB)
 local highlights=Image(64,64,ColorMode.RGB)
 local body={}
 for _,p in ipairs(contour) do
  local topWeight=math.max(0,(58-p[2])/54)
  body[#body+1]={round(32+(p[1]-32)*(1-0.10*t)),round(p[2]+6*t*topWeight)}
 end
 polygon(fur,body,gray,2)
 local function bean(base,x,y,dx,dy,sx,sy)
  local points={}
  for _,p in ipairs(base) do
   points[#points+1]={round(x+dx*t+p[1]*(1-sx*t)),round(y+dy*t+p[2]*(1-sy*t))}
  end
  local mask=polygon(pads,points,pink,1)
  -- A small inset shadow along the upper inside edge makes pads sit within the fur.
  for yy=0,62 do for xx=1,62 do
   if mask[yy*64+xx] and pads:getPixel(xx,yy)==pink
    and pads:getPixel(xx,yy-1)==ink then pads:drawPixel(xx,yy,shade) end
  end end
  local hx=round(x+dx*t+3);local hy=round(y+dy*t+3)
  for yy=hy,hy+2 do for xx=hx,hx+2 do
   if pads:getPixel(xx,yy)==pink or pads:getPixel(xx,yy)==shade then highlights:drawPixel(xx,yy,light) end
  end end
 end
 bean(toe,21,14,2,6,0.13,0.40)
 bean(toe,35,12,-1,7,0.13,0.40)
 bean(toe,12,27,3,3,0.23,0.24)
 bean(toe,45,27,-4,3,0.23,0.24)
 bean(pad,22,32,1,2,0.10,0.12)
 return fur,pads,highlights
end
for i,t in ipairs(amounts) do
 local frame=i==1 and sprite.frames[1] or sprite:newEmptyFrame()
 frame.duration=0.035
 local fur,pads,highlights=drawPose(t)
 sprite:newCel(sprite.layers[1],frame,fur,Point(0,0))
 sprite:newCel(padLayer,frame,pads,Point(0,0))
 sprite:newCel(highlightLayer,frame,highlights,Point(0,0))
end
local tag=sprite:newTag(1,#amounts);tag.name='open-to-grip'
sprite:saveAs(out .. '/PawPoses.aseprite')
-- Full native timeline: ease into the grip, brief hold, slower release, open rest.
local indices={1,2,4,6,8,9,10,10,9,8,7,6,5,4,3,2,1}
local durations={60,35,35,35,35,40,45,45,45,45,45,45,45,45,45,45,180}
local cycle=Sprite(64,64,ColorMode.RGB)
cycle.layers[1].name=sprite.layers[1].name
for i=2,3 do local l=cycle:newLayer();l.name=sprite.layers[i].name end
for i,sourceIndex in ipairs(indices) do
 local frame=i==1 and cycle.frames[1] or cycle:newEmptyFrame()
 frame.duration=durations[i]/1000
 for li,layer in ipairs(sprite.layers) do
  local cel=layer:cel(sourceIndex)
  cycle:newCel(cycle.layers[li],frame,cel.image,cel.position)
 end
end
local cycleTag=cycle:newTag(1,#indices);cycleTag.name='grip-and-release'
cycle:saveAs(out .. '/PawCursor.aseprite')
cycle:close();sprite:close()
print('Saved ten native grip poses and a seventeen-frame grip/release cycle.')
