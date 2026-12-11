local basePath = GetWorkDir() .. "/../TreeData/"
local version = "1_0"
local path = basePath .. version .. "/"
local fileTree = path .. "tree.lua"

-- Ensure the versioned output directory exists before copying atlases or writing tree.lua.
MakeDir(path)

-- Copy data.json and the assets folder from the pinned GGG export release
-- https://github.com/grindinggear/poe2-skilltree-export/tree/1.0.0
-- into TreeData before running this script. The helper script
-- tools/Update-PoE2PassiveTree.ps1 performs this download and validation.
local fileGGGCloneFolder = basePath
local assetsFolder = basePath .. "assets"
local fileAssets = {
	"frame.json", "background.json", "skills.json", "skills-disabled.json", "mastery-effect-active.json", "mastery-effect-disabled.json", "group-background.json", "jewel.json", "jewel-radius.json", "line.json"
}

local json = require("dkjson")

local function sortKeyNumeric(a, b)
	local aNum = tonumber(a)
	local bNum = tonumber(b)
	if aNum and bNum and aNum ~= bNum then
		return aNum < bNum
	end
	return tostring(a) < tostring(b)
end

local function arcDirection(fromNode, toNode, edge)
	-- vectors from arc center to each node
	local v1x = fromNode.x - edge.orbitX
	local v1y = fromNode.y - edge.orbitY
	local v2x = toNode.x   - edge.orbitX
	local v2y = toNode.y   - edge.orbitY

	-- signed angle from v1 to v2, in (-pi, pi]
	local cross = v1x * v2y - v1y * v2x

	return cross > 0 and -1 or 1
end

-- GGG 1.0.0 recipes use item IDs such as "DilutedLiquidGreed".
-- PoB's existing oil atlas and recipe UI use the base oil names.
local function normaliseOilName(oil)
	oil = oil:gsub("^ConcentratedLiquid", "")
	oil = oil:gsub("^DilutedLiquid", "")
	oil = oil:gsub("^PotentLiquid", "")
	oil = oil:gsub("^Liquid", "")
	return oil
end

-- GGG uses JSON null IDs for inactive placeholder nodes. Only nodes with a
-- non-empty string ID are part of the active passive tree.
local function isActiveNode(node)
	return type(node) == "table" and type(node.id) == "string" and node.id ~= ""
end

local function CalcOrbitAngles(nodesInOrbit)
	local orbitAngles = { }

	if nodesInOrbit == 16 then
		-- Every 30 and 45 degrees, per https://github.com/grindinggear/skilltree-export/blob/3.17.0/README.md
		orbitAngles = { 0, 30, 45, 60, 90, 120, 135, 150, 180, 210, 225, 240, 270, 300, 315, 330 }
	elseif nodesInOrbit == 40 then
		-- Every 10 and 45 degrees
		orbitAngles = { 0, 10, 20, 30, 40, 45, 50, 60, 70, 80, 90, 100, 110, 120, 130, 135, 140, 150, 160, 170, 180, 190, 200, 210, 220, 225, 230, 240, 250, 260, 270, 280, 290, 300, 310, 315, 320, 330, 340, 350 }
	else
		-- Uniformly spaced
		for i = 0, nodesInOrbit do
			orbitAngles[i + 1] = 360 * i / nodesInOrbit
		end
	end

	for i, degrees in ipairs(orbitAngles) do
		orbitAngles[i] = math.rad(degrees)
	end

	return orbitAngles
end

local function baseTree(idPassiveTree)
	return {
		["tree"] = idPassiveTree,
		["min_x"]= 0,
		["min_y"]= 0,
		["max_x"]= 0,
		["max_y"]= 0,
		["classes"] = { },
		["groups"] = { },
		["nodes"]= { },
		["assets"]={ },
		["ddsCoords"] = { },
		["jewelSlots"] = { },
		["constants"]= { -- calculate this
			["classes"]= {
				["StrDexIntClass"]= 0,
				["StrClass"]= 1,
				["DexClass"]= 2,
				["IntClass"]= 3,
				["StrDexClass"]= 4,
				["StrIntClass"]= 5,
				["DexIntClass"]= 6
			},
			["characterAttributes"]= {
				["Strength"]= 0,
				["Dexterity"]= 1,
				["Intelligence"]= 2
			},
			["PSSCentreInnerRadius"]= 130,
			["skillsPerOrbit"]= { },
			["orbitAnglesByOrbit"] = { },
			["orbitRadii"]= {
				0, 82, 162, 335, 493, 662, 846, 251, 1080, 1322
			},
		},
		["nodeOverlay"] = {
			Normal = {
				alloc = "PSSkillFrameActive",
				path = "PSSkillFrameHighlighted",
				unalloc = "PSSkillFrame",
			},
			Notable = {
				alloc = "NotableFrameAllocated",
				path = "NotableFrameCanAllocate",
				unalloc = "NotableFrameUnallocated",
			},
			Keystone = {
				alloc = "KeystoneFrameAllocated",
				path = "KeystoneFrameCanAllocate",
				unalloc = "KeystoneFrameUnallocated",
			},
			Socket = {
				alloc = "JewelFrameAllocated",
				path = "JewelFrameCanAllocate",
				unalloc = "JewelFrameUnallocated",
			},
		},
		["connectionArt"] = {
			default = "Character",
			ascendancy = "CharacterAscendancy",
		},
	}
end

-- load and decode the data.json file
local file, err = io.open(fileGGGCloneFolder .. "\\data.json", "r")

if file == nil then
	printf("Error opening file " .. fileGGGCloneFolder .. "\\data.json")
	printf(err)
	return
end

local content = file:read("*a")
file:close()
local data, pos, err = json.decode(content, 1, nil)
if err then
	printf("Error decoding JSON: " .. err)
	return
end

local tree = baseTree(data.tree)

-- jewelSlots
for _, jewelSlot in ipairs(data.jewelSlots) do
	table.insert(tree.jewelSlots, jewelSlot)
end

-- build classes
local ascendancySearchNameById  = { }
local ascendancyReplacements = {
	["Lich"] = "Abyssal Lich"
}
for i,class in ipairs(data.classes) do
	if #class.ascendancies == 0 then
		print("Skipping class " .. class.name .. " because it has no ascendancy classes")
		goto classContinue
	end

	local classData = {
		["base_dex"] = class.base_dex,
		["base_int"] = class.base_int,
		["base_str"] = class.base_str,
		["name"] = class.name,
		["integerId"] = i - 1,
		["ascendancies"] = { },
		["background"] = {
			active={
				height=2000,
				width=2000
			},
			bg={
				height=2000,
				width=2000
			},
			height=1500,
			image="class" .. class.name ..":Class0",
			section="AscendancyBackground",
			width=1500,
			x= 0,
			y= 0,
		}
	}

	for indexAscendancy, ascendancy in ipairs(class.ascendancies) do
		-- dkjson represents JSON null with a sentinel value, which is truthy in Lua.
		-- Only create selectable ascendancies when GGG supplies a real name.
		if type(ascendancy.name) ~= "string" or ascendancy.name == "" then
			print("Skipping unnamed ascendancy entry " .. tostring(ascendancy.id) .. " for class " .. class.name)
			goto nextAscendancy
		end
		local imageName = "class" .. class.name .. ":Class" .. indexAscendancy
		
		local ascendancyData = {
			["internalId"] = ascendancy.id,
			["name"] = ascendancy.name,
			["id"] = ascendancy.name,
			["background"] = {
				height=1500,
				image= imageName,
				section="AscendancyBackground",
				width=1500,
				x= ascendancy.offsetX,
				y= ascendancy.offsetY,
			},
		}
		ascendancySearchNameById[ascendancy.id] = ascendancy.name
		table.insert(classData.ascendancies, ascendancyData)
		:: nextAscendancy ::
	end

	table.insert(tree.classes, classData)

	-- Load background-[class] dynamically
	table.insert(fileAssets, "background-" .. string.lower(class.name) .. ".json")
	:: classContinue ::
end

local orbitsConstants = { }

-- build groups
print("Building groups")
for groupId, group in pairsSortByKey(data.groups) do
	local groupData = {
		["x"] = round(group.x, 2),
		["y"] = round(group.y, 2),
		["orbits"] = group.orbits,
		["nodes"] = { },
	}
	for _, node in ipairs(group.nodes) do
		if not isActiveNode(data.nodes[node]) then
			printf("Skipping inactive node " .. tostring(node) .. " without a string ID")
			goto nextGroupNode
		end
		table.insert(groupData.nodes, tonumber(node))
		:: nextGroupNode ::
	end
	tree.groups[tonumber(groupId)] = groupData
end

-- build nodes
print("Building nodes")
local attributesNodesId = {26297, 14927, 57022}
local ascendancyGroups = { }
local classesNodeIds = { }

for id, node in pairsSortByKey(data.nodes) do
	if not isActiveNode(node) then
		printf("Node with id " .. tostring(id) .. " is inactive or has no string ID, skipping")
		goto nextNode
	end

	local nodeId = tonumber(id == "root" and 0 or id)
	local nodeData = {
		["group"] = node.group,
		["orbit"] = node.orbit,
		["skill"] = nodeId,
		["stringId"] = type(node.id) == "string" and node.id or nil,
		["orbitIndex"] = node.orbitIndex,
		["isBlighted"] = node.isBlighted,
		["isMultipleChoiceVariant"] = node.isMultipleChoiceVariant,
		["multipleChoiceParent"] = node.multipleChoiceParent,
		["variantEffects"] = node.variantEffects,
		["grantedPassivePoints"] = node.grantedPassivePoints,
		["passivePointsGranted"] = node.passivePointsGranted,
		["weaponPassivePointsGranted"] = node.weaponPassivePointsGranted,
		["grantedSkill"] = node.grantedSkill,
		["grantedStrength"] = node.grantedStrength,
		["grantedDexterity"] = node.grantedDexterity,
		["grantedIntelligence"] = node.grantedIntelligence,
		["keystonesInRadius"] = node.keystonesInRadius,
		["hideConnection"] = node.hideConnection,
		["icon"] = node.icon,
		["name"] = escapeGGGString(node.name),
		["isNotable"] = node.isNotable,
		["isKeystone"] = node.isKeystone,
		["isOnlyImage"] = node.isMastery,
		["activeEffectImage"] =  node.activeEffectImage,
		["isAscendancyStart"] = node.isAscendancyStart,
		["isMultipleChoice"] = node.isMultipleChoice,
		["isMultipleChoiceOption"] = node.isMultipleChoiceOption,
		["isFreeAllocate"] = node.isFree,
		["ascendancyName"] = node.ascendancyId and ascendancySearchNameById[node.ascendancyId] or nil,
		["connections"] = { }
	}

	-- Fix background for ascendancyStart
	if node.ascendancyId then
		if not node.isJewelSocket then
			nodeData["nodeOverlay"] = {
				alloc = node.isNotable and "AscendancyFrameNotableAllocated" or "AscendancyFrameNormalAllocated",
				path =  node.isNotable and "AscendancyFrameNotableCanAllocate" or "AscendancyFrameNormalCanAllocate",
				unalloc = node.isNotable and "AscendancyFrameNotableUnallocated" or "AscendancyFrameNormalUnallocated"
			}
		else
			nodeData["containJewelSocket"] =  true
			nodeData["nodeOverlay"] = {
				alloc = "JewelSocketAltActive",
				path =  "JewelSocketAltCanAllocate",
				unalloc = "JewelSocketAltNormal"
			}
		end
		local ascendancyName = ascendancySearchNameById[node.ascendancyId]
		ascendancyGroups = ascendancyGroups or { }
		ascendancyGroups[ascendancyName] = ascendancyGroups[ascendancyName] or { }
		ascendancyGroups[ascendancyName].startId = node.isAscendancyStart and nodeId or ascendancyGroups[ascendancyName].startId
		ascendancyGroups[ascendancyName][node.group] = true
	else
		nodeData["isJewelSocket"] = node.isJewelSocket

		-- enable support for voices_jewel_slot[n] in GrantedPassiveSkills
		nodeData["aliasPassiveSocket"] = node.isJewelSocket and node.isBlighted and node.id or nil
		nodeData["noRadius"] = node.isJewelSocket and node.isBlighted and true or nil

		if node.isBlighted then
			nodeData["nodeOverlay"] = {
				alloc = "BlightedNotableFrameAllocated",
				path =  "BlightedNotableFrameCanAllocate",
				unalloc = "BlightedNotableFrameUnallocated"
			}
		end
		-- recalculate max and min
		local group = tree.groups[node.group]
		tree.min_x = math.min(tree.min_x, group.x)
		tree.min_y = math.min(tree.min_y, group.y)
		tree.max_x = math.max(tree.max_x, group.x)
		tree.max_y = math.max(tree.max_y, group.y)
	end

	-- build flavor text
	if node.flavourText and #node.flavourText > 0 then
		nodeData.flavourText = table.concat(node.flavourText, '\\n')
	end
	-- preserve anoint recipes while converting GGG oil item IDs to PoB's oil names
	if node.recipe and #node.recipe > 0 then
		nodeData.recipe = { }
		for _, oil in ipairs(node.recipe) do
			local oilName = normaliseOilName(oil)
			table.insert(nodeData.recipe, oilName)
		end
	end

	-- build node stats
	if node.stats and #node.stats > 0 then
		nodeData.stats = { }
		for _, stat in ipairs(node.stats) do
			table.insert(nodeData.stats, sanitiseText(escapeGGGString(stat)))
		end
	end

	-- build attribute nodes
	if node.isGenericAttribute == true then
		nodeData["isAttribute"] = true
		nodeData["options"] = { }
		for i, overrideId in ipairs(attributesNodesId) do
			local overrideNode =  data.skillOverrides[tostring(overrideId)]
			if overrideNode == nil then
				printf("Override node ".. overrideId .. " not found")
				return
			end
			local optionData = {
				["id"] = overrideId,
				["name"] = overrideNode.name,
				["icon"] = overrideNode.icon,
				["stats"] = { }
			}
			for _, statDesc in ipairs(overrideNode.stats) do
				table.insert(optionData.stats, sanitiseText(escapeGGGString(statDesc)))
			end

			table.insert(nodeData["options"], optionData)
		end
	end

	-- build classes start
	if node.classStartIndex  and #node.classStartIndex > 0 then
		nodeData.classesStart = { }
		for _, classStartIndex in ipairs(node.classStartIndex) do
			local className = data.classes[classStartIndex + 1].name
			table.insert(nodeData.classesStart, className)
			table.insert(classesNodeIds, nodeId)
		end
	end

	-- build connections
	-- GGG's 1.0.0 export stores curved-edge metadata in node.connections.
	-- The older node.edges + data.edges layout is retained as a fallback so
	-- this generator can still process earlier exports if needed.
	local connectionByTarget = { }
	for _, connection in ipairs(node.connections or { }) do
		connectionByTarget[tostring(connection.to)] = connection
	end

	local nodeInCount = 0
	if node.edges and data.edges then
		nodeInCount = #node.edges - #(node.out or { })
	end

	for index, nodeIdOut in ipairs(node.out or { }) do
		local targetNode = data.nodes[tostring(nodeIdOut)]
		if targetNode == nil then
			printf("Skipping missing connection target " .. tostring(nodeIdOut) .. " from " .. tostring(nodeId))
			goto nextOrbit
		end

		-- Skip nodes that GGG marks as inactive with a null/missing string ID.
		if not isActiveNode(targetNode) then
			goto nextOrbit
		end

		local orbitDataSearch = connectionByTarget[tostring(nodeIdOut)]
		if orbitDataSearch == nil and node.edges and data.edges then
			local edgeIndex = node.edges[nodeInCount + index] + 1
			orbitDataSearch = data.edges[edgeIndex]
		end

		-- Most links are straight. GGG only supplies metadata for the
		-- connections that need a specific orbit/arc.
		local nodeOrbit = 0
		if orbitDataSearch and orbitDataSearch.orbit ~= nil then
			if orbitDataSearch.orbit == 0 and not orbitDataSearch.orbitX and not orbitDataSearch.orbitY then
				nodeOrbit = 0x7FFFFFFF
			elseif orbitDataSearch.orbitX and orbitDataSearch.orbitY then
				nodeOrbit = (orbitDataSearch.orbit + 1) * arcDirection(node, targetNode, orbitDataSearch)
			end
		end

		local connectionData = {
			id = tonumber(nodeIdOut),
			orbit = nodeOrbit
		}
		table.insert(nodeData.connections, connectionData)
		:: nextOrbit ::
	end

	-- build unlock constraint
	if node.unlockConstraint ~= nil then
		nodeData["connectionArt"] = "CharacterPlanned"
		nodeData["unlockConstraint"] = {
			["ascendancy"] = ascendancySearchNameById[node.unlockConstraint.ascendancy],
			["nodes"] = node.unlockConstraint.nodes,
		}

		if not node.isMastery then
			nodeData["nodeOverlay"] = {
				["alloc"] = "OracleFrameAllocated",
				["path"] = "OracleFrameCanAllocate",
				["unalloc"] = "OracleFrameUnallocated",
			}
		end
	end

	orbitsConstants[node.orbit + 1] = math.max(orbitsConstants[node.orbit + 1] or 1, node.orbitIndex)
	tree.nodes[nodeId] =  nodeData
	:: nextNode ::
end

-- Build isSwitchable / overridePairs
for _, classData in ipairs(data.classes) do
	if classData.overridePairs then
		for nodeId, replaceNodeId in pairsSortByKey(classData.overridePairs) do
			local sourceNode = tree.nodes[tonumber(nodeId)]
			if sourceNode == nil then
				printf("Not Node for override found for " .. nodeId)
				goto nextReplacement
			end
			local replaceNode = data.skillOverrides[tostring(replaceNodeId)]
			if replaceNode == nil then
				printf("Not skillOverrides for override found for " .. replaceNodeId)
				goto nextReplacement
			end

			if #replaceNode > 0 then
				replaceNode = replaceNode[1]
			end

			sourceNode["isSwitchable"] = true
			sourceNode.options = sourceNode.options or { }

			local replaceNodeData = {
				["icon"] = replaceNode.icon,
				["id"] = replaceNodeId,
				["name"] =  escapeGGGString(replaceNode.name),
				["stats"] = { }
			}

			for _, statDesc in ipairs(replaceNode.stats) do
				table.insert(replaceNodeData.stats, sanitiseText(escapeGGGString(statDesc)))
			end

			sourceNode.options[classData.name] = replaceNodeData
			:: nextReplacement ::
		end
	end
	for _, ascendancyData in ipairs(classData.ascendancies) do
		if ascendancyData.overridePairs then
			for nodeId, replaceNodeId in pairsSortByKey(ascendancyData.overridePairs) do
				local sourceNode = tree.nodes[tonumber(nodeId)]
				if sourceNode == nil then
					printf("Not Node for override found for " .. nodeId)
					goto nextReplacement
				end
				local replaceNode = data.skillOverrides[tostring(replaceNodeId)]
				if replaceNode == nil then
					printf("Not skillOverrides for override found for " .. replaceNodeId)
					goto nextReplacement
				end

				if #replaceNode > 0 then
					replaceNode = replaceNode[1]
				end

				sourceNode["isSwitchable"] = true
				sourceNode.options = sourceNode.options or { }

				local replaceNodeData = {
					["icon"] = replaceNode.icon,
					["id"] = replaceNodeId,
					["name"] =  escapeGGGString(replaceNode.name),
					["ascendancyName"] = ascendancyData.name,
					["stats"] = { },					
				}

				for _, statDesc in ipairs(replaceNode.stats) do
					table.insert(replaceNodeData.stats, sanitiseText(escapeGGGString(statDesc)))
				end

				sourceNode.options[ascendancyData.name] = replaceNodeData
				:: nextReplacement ::
			end
		end
	end
end

-- updating skillsPerOrbit
for i, orbit in ipairs(orbitsConstants) do
	-- only numbers base on 12
	orbit = i == 1 and orbit or math.ceil(orbit / 12) * 12
	tree.constants.skillsPerOrbit[i] = orbit
end

-- calculate the orbit radius
for orbit, skillsInOrbit in ipairs(tree.constants.skillsPerOrbit) do
	tree.constants.orbitAnglesByOrbit[orbit] = CalcOrbitAngles(skillsInOrbit)
end

-- Update position of ascendancy base on min / max 
-- get the orbit radius + hard-coded value, calculate the angle of the class start
-- translate the ascendancy to the new position in arc position
local widthTree, heightTree = tree.max_x - tree.min_x, tree.max_y - tree.min_y
local radiusTree = (math.max(widthTree, heightTree) + 700) / 2
local arcAngle = { [0] = 0, [1] = 0, [2] = 12, [3] = 24, [4] = 36, [5] = 48, [6] = 60, [7] = 72, [8] = 84, [9] = 96 }
for i, classId in ipairs(classesNodeIds) do
	local nodeStart = tree.nodes[classId]
	local group = tree.groups[nodeStart.group]
	local angleToCenter = math.atan2(group.y, group.x)
	local hardCoded = radiusTree + 2800

	-- calculate how many ascendancies in that place?
	local total = 0
	local classes = { }

	for _, class in ipairs(tree.classes) do
		for _, nodeClasses in ipairs(nodeStart.classesStart) do
			if nodeClasses == class.name then
				total = total + #class.ascendancies
				table.insert(classes, class)
			end
		end
	end

	local startAngle = angleToCenter - math.rad(arcAngle[total] / 2)
	local angleStep = math.rad(arcAngle[total] / (total - 1)) or 0
	local j = 1
	for _, class in ipairs(classes) do
		for _, ascendancy in ipairs(class.ascendancies) do
			--printf("Positioning ascendancy " .. ascendancy.name .. " for class " .. class.name)
			
			local angle = startAngle + (j - 1) * angleStep
			local cX = hardCoded * math.cos(angle)
			local cY = hardCoded * math.sin(angle)

			local info = ascendancyGroups[ascendancy.id]
			if info == nil then
				printf("Ascendancy group " .. ascendancy.id .. " not found")
				goto continuePositioning
			end
			local ascendancyNode = tree.nodes[info.startId]
			if ascendancyNode == nil then
				printf("Ascendancy node " .. ascendancy.id .. " not found")
				goto continuePositioning
			end

			ascendancy.background.x = cX
			ascendancy.background.y = cY

			local groupAscendancy = tree.groups[ascendancyNode.group]

			local innerRadius= dat("ascendancy"):GetRow("Id", ascendancy.internalId).distanceTree

			local newInnerX = cX + math.cos(angleToCenter) * innerRadius
			local newInnerY = cY + math.sin(angleToCenter) * innerRadius

			local nodeAngle = tree.constants.orbitAnglesByOrbit[ascendancyNode.orbit + 1][ascendancyNode.orbitIndex + 1]
			local orbitRadius = tree.constants.orbitRadii[ascendancyNode.orbit + 1]
			local newX = newInnerX - math.sin(nodeAngle) * orbitRadius
			local newY = newInnerY + math.cos(nodeAngle) * orbitRadius

			local offsetX = newX - groupAscendancy.x
			local offsetY = newY - groupAscendancy.y

			-- now update the whole groups with the offset
			for groupId, value in pairsSortByKey(info, sortKeyNumeric) do
				if type(value) == "boolean" then
					local group = tree.groups[groupId]
					group.x = group.x + offsetX
					group.y = group.y + offsetY

					-- recalculate min / max
					tree.min_x = math.min(tree.min_x, group.x - hardCoded / 2)
					tree.min_y = math.min(tree.min_y, group.y - hardCoded / 2)
					tree.max_x = math.max(tree.max_x, group.x + hardCoded / 2)
					tree.max_y = math.max(tree.max_y, group.y + hardCoded / 2)
				end
			end

			j = j + 1
			:: continuePositioning ::
		end
	end
end

printf("Fixing replace ascendancies position...")
for from, to in pairsSortByKey(ascendancyReplacements) do
	local fromAscendancy
	local toAscendancy
	for _, class in ipairs(tree.classes) do
		for _, ascendancy in ipairs(class.ascendancies) do
			if ascendancy.name == from then
				fromAscendancy = ascendancy
			end
			if ascendancy.name == to then
				toAscendancy = ascendancy
			end
		end
	end

	if fromAscendancy == nil then
		printf("From ascendancy " .. from .. " not found")
		goto continueReplace
	end
	if toAscendancy == nil then
		printf("To ascendancy " .. to .. " not found")
		goto continueReplace
	end

	fromAscendancy.replaceBy = to
	toAscendancy.replace = from

	toAscendancy.background.x = fromAscendancy.background.x
	toAscendancy.background.y = fromAscendancy.background.y

	:: continueReplace ::
end

-- build spriteCoords
tree.spriteCoords = { }

-- Build frame coords info
for _, strFile in ipairs(fileAssets) do
	local fileName = assetsFolder .. "\\" .. strFile
	local file, err = io.open(fileName, "r")
	if file == nil then
		printf("Error opening file " .. fileName)
		printf(err)
		return
	end

	local content = file:read("*a")
	file:close()
	local dataFrame, pos, err = json.decode(content, 1, nil)
	if err then
		printf("Error decoding JSON: " .. err)
		return
	end

	-- this file contains frame & meta
	local fileNameMeta =  dataFrame.meta.image
	local copied, copyErr = copyFile(assetsFolder .. "\\" .. fileNameMeta, path .. fileNameMeta)
	if not copied then
		printf("Error copying asset " .. fileNameMeta)
		printf(copyErr)
		return
	end

	tree.spriteCoords[fileNameMeta] = { }
	for name, frameData in pairsSortByKey(dataFrame.frames) do
		local a, b = name:match("([^:]+):([^:]+)")
		if a == "startNode" and b == "MainCircle" then
			b = "BGTree"
		elseif a == "startNode" and b == "MainCircleActive" then
			b = "BGTreeActive"
		elseif a == "frame" and b == "AscendancyStartNode" then
			b = "AscendancyMiddle"
		elseif a:sub(1,5) == "class" then
			-- Enable class and ascendancies background
			b = a .. ":" .. b
		end
		local frame = frameData.frame
		local internalName = b or a
		local coords = {
			x = frame.x,
			y = frame.y,
			w = frame.w,
			h = frame.h
		}
		tree.spriteCoords[fileNameMeta][internalName] = coords

		-- GGG 1.0.0 packs connector art into line.webp. PoB expects the
		-- same connector names with Character/CharacterAscendancy/
		-- CharacterPlanned prefixes, so expose aliases for all three.
		if a == "line" then
			tree.spriteCoords[fileNameMeta]["Character" .. internalName] = coords
			tree.spriteCoords[fileNameMeta]["CharacterAscendancy" .. internalName] = coords
			tree.spriteCoords[fileNameMeta]["CharacterPlanned" .. internalName] = coords
		end
	end
end
-- Reuse the existing PoB oil atlas. GGG 1.0.0 recipe IDs are normalised
-- to the same 13 oil names used by the atlas and the tree tooltip renderer.
local oilAtlasName = "oils_108_108_RGBA.dds.zst"
local oldTreeFile, oldTreeErr = io.open(basePath .. "0_5\\tree.lua", "r")
if oldTreeFile == nil then
	printf("Unable to read the existing 0_5 tree data needed for the oil atlas")
	printf(oldTreeErr)
	return
end
local oldTreeText = oldTreeFile:read("*a")
oldTreeFile:close()
local oldTreeChunk, oldTreeLoadErr = loadstring(oldTreeText)
if oldTreeChunk == nil then
	printf("Unable to load the existing 0_5 tree data for the oil atlas")
	printf(oldTreeLoadErr)
	return
end
local oldTree = oldTreeChunk()
local oilCoords = oldTree.ddsCoords and oldTree.ddsCoords[oilAtlasName]
if oilCoords == nil then
	printf("The existing 0_5 tree data does not contain the oil atlas coordinates")
	return
end
tree.ddsCoords[oilAtlasName] = oilCoords
local copiedOilAtlas, oilCopyErr = copyFile(basePath .. "0_5\\" .. oilAtlasName, path .. oilAtlasName)
if not copiedOilAtlas then
	printf("Unable to copy the existing oil atlas into the new tree version")
	printf(oilCopyErr)
	return
end

-- Verify every converted recipe oil exists in the atlas before writing tree.lua.
for _, nodeData in pairs(tree.nodes) do
	if nodeData.recipe then
		for _, oilName in ipairs(nodeData.recipe) do
			if oilCoords[oilName] == nil then
				printf("Missing oil atlas entry for recipe oil " .. oilName)
				return
			end
		end
	end
end

-- Connector sprites now come from line.webp via spriteCoords aliases above.
-- Keep this empty so the old, non-existent per-connector PNG files are not loaded.
tree.assets = { }
printf("Generating lua tree file")
local out, err = io.open(fileTree, "w")
if out == nil then
	printf("Error opening file " .. fileTree)
	printf(err)
	return
end
out:write('return ')
writeLuaTable(out, tree, 1)
out:close()

-- Activate the generated tree only after tree.lua and all referenced assets
-- have been written successfully. Existing builds keep their original version.
local gameVersionsPath = basePath .. "../GameVersions.lua"
local versionsFile, versionsErr = io.open(gameVersionsPath, "r")
if versionsFile == nil then
	printf("Tree generated, but could not open GameVersions.lua for activation")
	printf(versionsErr)
	return
end

local versionsContent = versionsFile:read("*a")
versionsFile:close()

if not versionsContent:find('"1_0"', 1, true) then
	local listNeedle = 'treeVersionList = { "0_1", "0_2", "0_3", "0_4", "0_5" }'
	local listReplacement = 'treeVersionList = { "0_1", "0_2", "0_3", "0_4", "0_5", "1_0" }'
	local entryNeedle = '\t["0_5"] = {\n\t\tdisplay = "0_5",\n\t\tnum = 0.5,\n\t},'
	local entryReplacement = entryNeedle .. '\n\t["1_0"] = {\n\t\tdisplay = "1.0.0",\n\t\tnum = 1.0,\n\t},'

	local listStart, listEnd = versionsContent:find(listNeedle, 1, true)
	local entryStart, entryEnd = versionsContent:find(entryNeedle, 1, true)
	if not listStart or not entryStart then
		printf("Tree generated, but GameVersions.lua did not match the expected layout.")
		printf("Add 1_0 to treeVersionList and add treeVersions['1_0'] = { display = '1.0.0', num = 1.0 } manually.")
		return
	end

	versionsContent = versionsContent:sub(1, listStart - 1) .. listReplacement .. versionsContent:sub(listEnd + 1)
	entryStart, entryEnd = versionsContent:find(entryNeedle, 1, true)
	versionsContent = versionsContent:sub(1, entryStart - 1) .. entryReplacement .. versionsContent:sub(entryEnd + 1)

	local tempPath = gameVersionsPath .. ".tmp"
	local tempFile, tempErr = io.open(tempPath, "w")
	if tempFile == nil then
		printf("Tree generated, but could not write GameVersions.lua")
		printf(tempErr)
		return
	end
	tempFile:write(versionsContent)
	tempFile:close()

	local backupPath = gameVersionsPath .. ".previous"
	os.remove(backupPath)
	local backedUp, backupErr = os.rename(gameVersionsPath, backupPath)
	if not backedUp then
		os.remove(tempPath)
		printf("Tree generated, but could not safely replace GameVersions.lua")
		printf(backupErr)
		return
	end

	local renamed, renameErr = os.rename(tempPath, gameVersionsPath)
	if not renamed then
		os.rename(backupPath, gameVersionsPath)
		os.remove(tempPath)
		printf("Tree generated, but could not activate version 1.0.0")
		printf(renameErr)
		return
	end
	os.remove(backupPath)
	print("Activated passive tree version 1.0.0. Restart Path of Building to load it.")
else
	print("Passive tree version 1.0.0 is already registered.")
end

print("Done")