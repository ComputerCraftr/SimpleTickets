{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Auth.Permissions where

import Data.Text (Text)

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
