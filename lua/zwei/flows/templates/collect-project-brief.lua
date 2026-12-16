local flow = require "zwei.flow"
local f = flow.new {
  name = "Collect Project Brief",
  icon = "list.bullet.rectangle",
  summary = "Collect project details in a designed form and turn the submitted values into a brief",
}

local start = f:command { "Collect Project Brief" }
local form = f:designer_form {
  design = {
    children = {
      {
        children = {},
        id = "summary",
        kind = "text",
        props = {
          style = "caption",
          text = "Enter the project details to make a brief.",
        },
      },
      {
        children = {
          {
            children = {},
            id = "name",
            kind = "field",
            props = {
              bind = "project",
              label = "Project name",
              on_submit = "submit",
              placeholder = "Website refresh",
            },
          },
          {
            children = {},
            id = "priority",
            kind = "segmented",
            props = {
              bind = "priority",
              choices = { "Normal", "High" },
              label = "Priority",
            },
          },
          {
            children = {},
            id = "hours",
            kind = "stepper",
            props = {
              bind = "hours",
              label = "Estimated hours",
              max = 100,
              min = 0,
              value = 2,
            },
          },
          {
            children = {},
            id = "review",
            kind = "toggle",
            props = {
              bind = "review",
              label = "Request a review",
              value = false,
            },
          },
        },
        id = "details",
        kind = "card",
        props = {
          gap = 12,
          pad = 14,
          style = "glass",
        },
      },
      {
        children = {
          {
            children = {},
            id = "space",
            kind = "spacer",
            props = {
              grow = true,
            },
          },
          {
            children = {},
            id = "cancel",
            kind = "button",
            props = {
              label = "Cancel",
              on_click = "cancel",
            },
          },
          {
            children = {},
            id = "submit",
            kind = "button",
            props = {
              label = "Create Brief",
              on_click = "submit",
              style = "primary",
            },
          },
        },
        id = "buttons",
        kind = "row",
        props = {
          gap = 8,
        },
      },
    },
    id = "root",
    kind = "col",
    props = {
      gap = 14,
      pad = 22,
      title = "Project Intake",
      width = 520,
    },
  },
}
local brief = f:text {
  [[
Project: {input.project}
Priority: {input.priority}
Estimated hours: {input.hours}
Review requested: {input.review}]],
}
local show = f:show { "Project Brief" }

f:wire(start, form, brief, show)

return f

--[[ zwei:layout
start 80 140
form 330 140
brief 580 140
show 830 140
]]
