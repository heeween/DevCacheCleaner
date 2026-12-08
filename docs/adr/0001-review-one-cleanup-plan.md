# Review one cleanup plan before applying changes

The full cleanup workflow can combine changes that depend on each other, such as switching a project to another browser build before removing its current one. Show the selected changes and known dependencies on one review screen so users can see their combined effects before approving them. Permanent deletion requires its own confirmation, even when the user has approved the cleanup plan.

A known dependency blocks removal while it still uses the target. Items marked **Usage Unknown** start unselected and can only be moved to Trash by explicit selection. This lets users act on incomplete information with a recovery path.

If an action fails, skip actions that depend on it and continue independent actions. Report each outcome as succeeded, failed, or skipped, with the reason for any failure or skip.
