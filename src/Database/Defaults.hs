{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Database.Defaults where

import Data.Text (Text)

customerRoleCode :: Text
customerRoleCode = "customer"

adminRoleCode :: Text
adminRoleCode = "admin"

staffRoleCodes :: [Text]
staffRoleCodes = ["agent", "supervisor", adminRoleCode]

primaryCompanyName :: Text
primaryCompanyName = "SimpleTickets HQ"

priorityName :: Text
priorityName = "Normal"

inboxName :: Text
inboxName = "Support"

ticketTypeName :: Text
ticketTypeName = "Question"

sourceName :: Text
sourceName = "Web"

messageThread :: Text
messageThread = "Message"

noteThread :: Text
noteThread = "Note"

eventThread :: Text
eventThread = "EventInfo"

statusCode :: Text
statusCode = "active"
