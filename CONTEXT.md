# DevCacheCleaner

DevCacheCleaner helps people understand and manage disk usage, installed tools, and local app data on a Mac.

## Language

**Full Cleanup Workflow**:
The set of operations for reviewing disk usage, clearing caches by site, removing unused tool versions, uninstalling apps and their background helpers, changing a project's tool versions, and permanently deleting selected items from Trash.
_Avoid_: Cache cleanup as a name for the entire workflow

**Cleanup Plan**:
The selected cleanup actions, the changes each action will make, and the known dependencies between targets and the apps, projects, or tools that use them.
_Avoid_: Delete list

**Cleanup Report**:
The outcome of each action in an applied Cleanup Plan, including the reason for a failure or a skipped action.

**Permanent Deletion**:
A cleanup action that removes selected data without a Trash recovery step.
_Avoid_: Move to Trash

**Known Dependency**:
An app, project, or tool with evidence that it currently needs a cleanup target.

**Usage Unknown**:
A cleanup target whose current usage cannot be determined from the available evidence.
_Avoid_: Unused

**SDK Inventory**:
The set of installed versions found in a target SDK directory. It describes what is installed and where each version lives.

**Project Discovery**:
A machine-wide search for project configuration files that can provide evidence about which installed tools and versions a project needs.

**Project Tool Change**:
A change to the tool version or runtime selected by one project.
_Avoid_: Machine-wide default change
