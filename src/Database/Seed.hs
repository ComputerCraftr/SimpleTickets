{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}
module Database.Seed
    ( seedDefaultData
    ) where

import ClassyPrelude.Yesod
import Model

-- | Idempotently populate reference lookup tables on startup and in tests.
seedDefaultData :: MonadIO m => ReaderT SqlBackend m ()
seedDefaultData = do
    mapM_ (void . insertBy) defaultStatuses
    mapM_ (void . insertBy) defaultPriorities
    mapM_ (void . insertBy) defaultTypes
    mapM_ (void . insertBy) defaultSources
    mapM_ (void . insertBy) defaultInboxes
    mapM_ (void . insertBy) defaultThreadTypes

defaultStatuses :: [TicketStatus]
defaultStatuses =
    [ TicketStatus "active"   "Active"   1 "#16a34a" "active"
    , TicketStatus "waiting"  "Waiting"  2 "#d97706" "active"
    , TicketStatus "resolved" "Resolved" 3 "#2563eb" "active"
    , TicketStatus "closed"   "Closed"   4 "#64748b" "active"
    ]

defaultPriorities :: [TicketPriority]
defaultPriorities =
    [ TicketPriority "Low"    1 "#64748b"
    , TicketPriority "Normal" 2 "#2563eb"
    , TicketPriority "High"   3 "#d97706"
    , TicketPriority "Urgent" 4 "#dc2626"
    ]

defaultTypes :: [TicketType]
defaultTypes =
    [ TicketType "Question" 1 "active"
    , TicketType "Problem"  2 "active"
    , TicketType "Incident" 3 "active"
    , TicketType "Feature"  4 "active"
    ]

defaultSources :: [TicketSource]
defaultSources =
    [ TicketSource "Email"
    , TicketSource "Web"
    , TicketSource "Phone"
    ]

defaultInboxes :: [Inbox]
defaultInboxes =
    [ Inbox "Support"
    , Inbox "Billing"
    , Inbox "Technical"
    ]

defaultThreadTypes :: [ThreadType]
defaultThreadTypes =
    [ ThreadType "Message"   True
    , ThreadType "Note"      True
    , ThreadType "EventInfo" False
    ]
