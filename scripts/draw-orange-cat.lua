-- Hand-authored pixel geometry. Run inside Aseprite; no source-image resizing.
local out = app.params['out']
assert(out and #out > 0, 'Pass --script-param out=/absolute/new-output-directory')
assert(not app.fs.isDirectory(out), 'Output directory already exists; choose a new version.')
app.fs.makeAllDirectories(out .. '/png')
app.fs.makeAllDirectories(out .. '/aseprite')
app.fs.makeAllDirectories(out .. '/frames')
app.fs.makeAllDirectories(out .. '/motion')
local gray = app.pixelColor.rgba(244,171,52,255)
local ink = app.pixelColor.rgba(8,8,8,255)
local contourInk = app.pixelColor.rgba(53,39,44,255)
local iris = app.pixelColor.rgba(201,143,85,255)
local glint = app.pixelColor.rgba(255,251,239,255)
local earPink = app.pixelColor.rgba(194,112,59,255)
local blush = app.pixelColor.rgba(239,144,91,255)
local nosePink = app.pixelColor.rgba(219,113,63,255)
local cream = app.pixelColor.rgba(255,241,213,255)
local stripe = app.pixelColor.rgba(171,105,42,255)
local poses = {
  {name='정면', dx=0, dy=0},
  {name='아래', dx=0, dy=4},
  {name='위', dx=0, dy=-4},
  {name='오른', dx=4, dy=0},
  {name='오른아래', dx=3, dy=3, tilt=0.05},
  {name='오른위', dx=3, dy=-3, tilt=-0.05},
  {name='졸림0.5', dx=0, dy=0, sleepy=1},
  {name='졸림1', dx=0, dy=0, sleepy=2},
  {name='졸림2', dx=0, dy=0, sleepy=3},
  {name='화남', dx=0, dy=0, angry=true},
}
local outline = {
 {6,29},{7,24},{9,20},{10,16},{12,13},{15,13},{19,17},{22,20},
 {27,19},{37,19},{42,20},{45,17},{49,13},{52,13},{54,16},{55,20},
 {57,24},{58,29},{58,36},{56,42},{52,47},{46,50},{39,52},
 {25,52},{18,50},{12,47},{8,42},{6,36}
}
local directions={
 {name='right',x=4,y=0},{name='up-right',x=3,y=-3},
 {name='up',x=0,y=-4},{name='up-left',x=-3,y=-3},
 {name='left',x=-4,y=0},{name='down-left',x=-3,y=3},
 {name='down',x=0,y=4},{name='down-right',x=3,y=3},
}
local amounts={0,0.05,0.16,0.35,0.60,0.83,1.05,1.08,1.025,1}
local eyeAmounts={0,0.4,0.75,1,1,1,1,1,1,1}
local clips={}
local states={{name='neutral',x=0,y=0}}
for _,d in ipairs(directions) do states[#states+1]=d end
for _,from in ipairs(states) do for _,to in ipairs(states) do
 if from.name~=to.name then
  local name=from.name..'_to_'..to.name
  clips[#clips+1]=name
  for i,t in ipairs(amounts) do
   local e=eyeAmounts[i]
   poses[#poses+1]={name=name..'-'..string.format('%02d',i),motion=true,
    dx=from.x+(to.x-from.x)*t,dy=from.y+(to.y-from.y)*t,
    eyeX=from.x+(to.x-from.x)*e,eyeY=from.y+(to.y-from.y)*e}
  end
 end
end end
for _,pose in ipairs(poses) do
 local sprite=Sprite(128,128,ColorMode.RGB)
 sprite.layers[1].name='얼굴 · 도트 실루엣'
 local face=Image(128,128,ColorMode.RGB)
 local details=Image(128,128,ColorMode.RGB)
 local eyeImage=Image(128,128,ColorMode.RGB)
 local rigShiftX,rigShiftY=0,0
 local function pixel(img,x,y,c)
  local yy=y
  for py=0,1 do for px=0,1 do
   local xx=x*2+px; local sy=yy*2+py
   if xx>=0 and xx<128 and sy>=0 and sy<128 then img:drawPixel(xx,sy,c) end
  end end
 end
 local function rect(img,x,y,w,h,c)
  for yy=y,y+h-1 do for xx=x,x+w-1 do pixel(img,xx,yy,c) end end
 end
 local function line(img,x0,y0,x1,y1,width,c)
  local dx=math.abs(x1-x0);local sx=x0<x1 and 1 or -1
  local dy=-math.abs(y1-y0);local sy=y0<y1 and 1 or -1
  local err=dx+dy
  while true do
   rect(img,x0,y0,width,width,c)
   if x0==x1 and y0==y1 then break end
   local e=2*err
   if e>=dy then err=err+dy;x0=x0+sx end
   if e<=dx then err=err+dx;y0=y0+sy end
  end
 end
 -- Scan-fill the individually authored stepped silhouette.
 for y=8,55 do for x=7,56 do
  local inside=false;local j=#outline
  for i=1,#outline do
   local a,b=outline[i],outline[j]
   if ((a[2]>y+0.5)~=(b[2]>y+0.5)) and x+0.5<(b[1]-a[1])*(y+0.5-a[2])/(b[2]-a[2])+a[1] then inside=not inside end
   j=i
  end
  if inside then pixel(face,x,y,gray) end
 end end
 for y=0,127 do for x=0,63 do
  face:drawPixel(127-x,y,face:getPixel(x,y))
 end end
 local dx,dy=0,0
 local function stroke(x,y,x2,y2,w) line(details,x+dx,y+dy,x2+dx,y2+dy,w or 2,ink) end
 local function eye(x,y)
  if pose.sleepy==3 then
   stroke(x,y+3,x+2,y+5,1);stroke(x+2,y+5,x+5,y+3,1)
  elseif pose.sleepy==2 then
   rect(details,x,y+3,6,1,ink)
  elseif pose.sleepy==1 then
   rect(details,x,y+2,6,1,ink)
   rect(details,x+1,y+3,4,2,ink)
  else
   rect(details,x+1,y,3,6,ink)
  end
 end
 -- Tiny orange nose and an expressive double curl on the cream muzzle.
 rect(details,30,35,2,1,nosePink)
 rect(details,31,36,1,2,nosePink)
 rect(details,31,39,1,1,ink)
 rect(details,30,40,1,1,ink)
 rect(details,28,41,2,1,ink)
 rect(details,27,39,1,2,ink)
 -- Bold cheek ticks are part of the orange cat's graphic character.
 rect(details,12,34,4,1,ink)
 rect(details,13,37,4,1,ink)
 eye(20,28)
 if pose.angry then stroke(19,24,25,26,1) end
 for y=0,127 do for x=0,63 do
  details:drawPixel(127-x,y,details:getPixel(x,y))
 end end
 -- Rebuild the silhouette from its contour, never resample raster pixels.
 -- Keep each eye, cheek mark and mouth rigid: only their anchors move.
 local vx,vy=pose.dx/4,pose.dy/4
 local faceTransform=function(x,y) return x,y end
 local strength=math.sqrt(vx*vx+vy*vy)
 if strength>0 then
  local ux,uy=vx/strength,vy/strength
  local along=1+0.105*strength
  local across=1-0.025*strength
  local anchorX,anchorY=31.5-ux*12,32-uy*10
  local function transform(x,y)
   local rx,ry=x-anchorX,y-anchorY
   local a=(rx*ux+ry*uy)*along
   local b=(-rx*uy+ry*ux)*across
   return anchorX+a*ux-b*uy,anchorY+a*uy+b*ux
  end
  faceTransform=transform
  local contour={}
  for i,p in ipairs(outline) do
   local x,y=transform(p[1],p[2]);contour[i]={x,y}
  end
  face=Image(128,128,ColorMode.RGB)
  for y=0,63 do
   local intersections={}
   local j=#contour
   for i,a in ipairs(contour) do
    local b=contour[j]
    if (a[2]>y+0.5)~=(b[2]>y+0.5) then
     intersections[#intersections+1]=a[1]+(y+0.5-a[2])*(b[1]-a[1])/(b[2]-a[2])
    end
    j=i
   end
   table.sort(intersections)
   for i=1,#intersections-1,2 do
    local left=math.ceil(intersections[i]-0.5)
    local right=math.ceil(intersections[i+1]-0.5)-1
    for x=math.max(0,left),math.min(63,right) do pixel(face,x,y,gray) end
   end
  end
  local visited={};local moved=Image(128,128,ColorMode.RGB)
  local function occupied(x,y)
   return x>=0 and x<64 and y>=0 and y<64 and app.pixelColor.rgbaA(details:getPixel(x*2,y*2))>0
  end
  for y=0,63 do for x=0,63 do
   local key=y*64+x
   if not visited[key] and occupied(x,y) then
    local points={{x,y}};visited[key]=true;local head=1;local sumX,sumY=0,0
    while head<=#points do
     local p=points[head];head=head+1;sumX=sumX+p[1];sumY=sumY+p[2]
     for oy=-1,1 do for ox=-1,1 do
      local nx,ny=p[1]+ox,p[2]+oy;local nk=ny*64+nx
      if not visited[nk] and occupied(nx,ny) then visited[nk]=true;points[#points+1]={nx,ny} end
     end end
    end
    local cx,cy=sumX/#points,sumY/#points
    local tx,ty=transform(cx,cy)
    -- All markings share the expression rig. Leading eyes cannot collide
    -- with cheek marks while the outer head follows behind.
    local gaze=0.75
    local isFeature=true
    if isFeature then
     local centerX,centerY=transform(31.5,34)
     tx=cx+centerX-31.5;ty=cy+centerY-34
    end
    local gx=isFeature and (pose.eyeX or pose.dx) or pose.dx
    local gy=isFeature and (pose.eyeY or pose.dy) or pose.dy
    local shiftX=math.floor(tx-cx+gx*gaze+0.5)
    local shiftY=math.floor(ty-cy+gy*gaze+0.5)
    rigShiftX,rigShiftY=shiftX,shiftY
    for _,p in ipairs(points) do pixel(moved,p[1]+shiftX,p[2]+shiftY,details:getPixel(p[1]*2,p[2]*2)) end
   end
  end end
 details=moved
 end
 -- Independent eye layer: keep the exact two eye clusters editable.
 -- The runtime can aim these without moving the mouth or cheek marks.
 if not pose.sleepy then
  for _,left in ipairs({20,38}) do
   for y=28,33 do for x=left,left+5 do
    local sx,sy=(x+rigShiftX)*2,(y+rigShiftY)*2
    local color=details:getPixel(sx,sy)
    pixel(eyeImage,x+rigShiftX,y+rigShiftY,color)
    pixel(details,x+rigShiftX,y+rigShiftY,0)
   end end
  end
 end
 -- One logical-pixel outer contour, rebuilt after each deformation.
 -- Keep it separate from the facial markings and the independent eyes.
 local border=Image(128,128,ColorMode.RGB)
 local function faceAt(x,y)
  return x>=0 and x<64 and y>=0 and y<64
   and app.pixelColor.rgbaA(face:getPixel(x*2,y*2))>0
 end
 for y=1,62 do for x=1,62 do
  if not faceAt(x,y) then
   local adjacent=false
   for oy=-1,1 do for ox=-1,1 do
    if faceAt(x+ox,y+oy) then adjacent=true end
   end end
   if adjacent then pixel(border,x,y,contourInk) end
  end
 end end
 -- Rebuild the cream bib and forehead blaze in the head's current geometry.
 local earImage=Image(128,128,ColorMode.RGB)
 local function coatPolygon(points,color)
  local transformed={}
  for _,p in ipairs(points) do
   local x,y=faceTransform(p[1],p[2]);transformed[#transformed+1]={x,y}
  end
  for y=0,63 do for x=0,63 do
   local inside=false;local j=#transformed
   for i,a in ipairs(transformed) do
    local b=transformed[j]
    if (a[2]>y+0.5)~=(b[2]>y+0.5) and x+0.5<(b[1]-a[1])*(y+0.5-a[2])/(b[2]-a[2])+a[1] then inside=not inside end
    j=i
   end
   if inside and faceAt(x,y) then pixel(earImage,x,y,color) end
  end end
 end
 coatPolygon({{29,19},{35,19},{35,29},{39,33},{43,35},{49,39},
  {49,47},{43,52},{21,52},{15,47},{15,39},{21,35},{25,33},{29,29}},cream)
 for _,side in ipairs({1,-1}) do
  for _,spec in ipairs({
   {color=earPink,points={{13,16},{15,17},{19,22},{12,23}}},
   {color=stripe,points={{24,20},{27,20},{27,24},{25,25}}},
  }) do
   local points={}
   for _,p in ipairs(spec.points) do points[#points+1]={side==1 and p[1] or 64-p[1],p[2]} end
   coatPolygon(points,spec.color)
  end
 end
 sprite.cels[1].image=face
 local contourLayer=sprite:newLayer();contourLayer.name='Outline'
 sprite:newCel(contourLayer,1,border,Point(0,0))
 local innerEars=sprite:newLayer();innerEars.name='Orange coat and cream bib'
 sprite:newCel(innerEars,1,earImage,Point(0,0))
 local layer=sprite:newLayer();layer.name='눈 · 입 · 표정'
 sprite:newCel(layer,1,details,Point(0,0))
 local eyes=sprite:newLayer();eyes.name='Eyes'
 sprite:newCel(eyes,1,eyeImage,Point(0,0))
 if pose.motion then
  sprite:saveAs(out..'/frames/'..pose.name..'.aseprite')
 else
  sprite:saveAs(out..'/aseprite/'..pose.name..'-dot.aseprite')
  sprite:saveCopyAs(out..'/png/'..pose.name..'-dot.png')
 end
 sprite:close()
end
-- Pairwise clips start at the exact previous pose and end at the exact next pose.
for _,name in ipairs(clips) do
 local timeline=Sprite{fromFile=out..'/frames/'..name..'-01.aseprite'}
 timeline.frames[1].duration=0.04
 for i=2,#amounts do
  local source=Sprite{fromFile=out..'/frames/'..name..'-'..string.format('%02d',i)..'.aseprite'}
  local frame=timeline:newEmptyFrame();frame.duration=0.04
  for li,layer in ipairs(source.layers) do
   local cel=layer:cel(1)
   if cel then timeline:newCel(timeline.layers[li],frame,cel.image,cel.position) end
  end
  source:close()
 end
 local tag=timeline:newTag(1,#amounts);tag.name=name
 timeline:saveAs(out..'/motion/'..name..'.aseprite')
 timeline:close()
end
print('Saved 72 direct transitions, 10 frames each; eyes lead the elastic head.')
