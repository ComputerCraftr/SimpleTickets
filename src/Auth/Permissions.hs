{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Auth.Permissions where

import Data.Text (Text)
import Prelude ((++), (<>))

createTickets :: Text
createTickets = "tickets.create"

viewOwnTickets :: Text
viewOwnTickets = "tickets.view_own"

viewAllTickets :: Text
viewAllTickets = "tickets.view_all"

manageTickets :: Text
manageTickets = "tickets.manage"

manageCustomers :: Text
manageCustomers = "customers.manage"

viewReports :: Text
viewReports = "reports.view"

manageSites :: Text
manageSites = "sites.manage"

manageAccounts :: Text
manageAccounts = "accounts.manage"

impersonateAccounts :: Text
impersonateAccounts = "accounts.impersonate"

inventoryGrants :: [(Text, Text, [Text])]
inventoryGrants =
    [ ("customer", "personal", basic)
    , ("agent", "sites", operations)
    , ("supervisor", "sites", operations ++ reporting)
    , ("inventory_manager", "company", operations ++ ["categories"])
    , ("finance", "company", "view" : finance)
    , ("admin", "all", operations ++ finance ++ ["categories", "bulk", "backdate", "currency"])
    ]
  where
    basic = ["view", "damage"]
    operations = basic ++ ["register", "edit", "assign", "transfer"]
    reporting = ["cost", "report", "export", "approve"]
    finance = reporting ++ ["value", "settings"]

inventory :: Text -> Text
inventory action = "inventory." <> action
