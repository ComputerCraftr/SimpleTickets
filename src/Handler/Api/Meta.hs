{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}
module Handler.Api.Meta
    ( getApiHealthR
    , getApiMetaR
    , getApiCustomersR
    , postApiCustomersR
    , getApiCompaniesR
    , postApiCompaniesR
    ) where

import qualified Data.Text as T
import Database.Persist.Sql (Single (..), fromSqlKey, rawSql, toSqlKey)
import Handler.Api.Types
import Import
import Network.HTTP.Types.Status (status201, status400)

getApiHealthR :: Handler Value
getApiHealthR = do
    rows <- runDB (rawSql "SELECT 1" [] :: DB [Single Int])
    returnJson $ object
        [ "status"  .= ("ok" :: Text)
        , "service" .= ("simple-tickets" :: Text)
        , "db"      .= (not (null rows))
        ]

getApiMetaR :: Handler Value
getApiMetaR = do
    (statuses, priorities, types, sources, inboxes, threadTypes, users, customers, companies) <- runDB $ do
        ss <- selectList [] [Asc TicketStatusDisplayOrder, Asc TicketStatusId]
        ps <- selectList [] [Asc TicketPriorityDisplayOrder, Asc TicketPriorityId]
        ts <- selectList [] [Asc TicketTypeDisplayOrder, Asc TicketTypeId]
        srcs <- selectList [] [Asc TicketSourceId]
        ibs <- selectList [] [Asc InboxId]
        tts <- selectList [] [Asc ThreadTypeId]
        us <- selectList [] [Asc UserId]
        cs <- selectList [] [Asc CustomerLastName, Asc CustomerFirstName, Asc CustomerId]
        cos <- selectList [] [Asc CompanyName, Asc CompanyId]
        return (ss, ps, ts, srcs, ibs, tts, us, cs, cos)

    returnJson $ object
        [ "statuses"    .= map statusJson statuses
        , "priorities"  .= map priorityJson priorities
        , "types"       .= map typeJson types
        , "sources"     .= map sourceJson sources
        , "inboxes"     .= map inboxJson inboxes
        , "threadTypes" .= map threadTypeJson threadTypes
        , "agents"      .= map agentJson users
        , "customers"   .= map customerJson customers
        , "companies"   .= map companyJson companies
        ]

getApiCustomersR :: Handler Value
getApiCustomersR = do
    customers <- runDB $ selectList [] [Asc CustomerLastName, Asc CustomerFirstName, Asc CustomerId]
    returnJson $ object [ "items" .= map customerJson customers ]

postApiCustomersR :: Handler Value
postApiCustomersR = do
    req <- requireCheckJsonBody :: Handler CreateCustomerReq
    let emailClean = nonEmptyTrim (ccrEmail req)
        firstClean = nonEmptyTrim (ccrFirstName req)
        lastClean  = nonEmptyTrim (ccrLastName req)
    when (isNothing emailClean && isNothing firstClean && isNothing lastClean) $
        sendStatusJSON status400 $ object
            [ "errors" .= (["Provide at least a customer name or email address."] :: [Text]) ]
    now <- liftIO getCurrentTime
    ent <- runDB $ insertEntity Customer
        { customerEmail     = emailClean
        , customerFirstName = firstClean
        , customerLastName  = lastClean
        , customerJobTitle  = nonEmptyTrim (ccrJobTitle req)
        , customerCompanyId = toSqlKey <$> ccrCompanyId req
        , customerPhone     = nonEmptyTrim (ccrPhone req)
        , customerMobile    = nonEmptyTrim (ccrMobile req)
        , customerAddress   = nonEmptyTrim (ccrAddress req)
        , customerCreatedAt = now
        , customerUpdatedAt = now
        }
    sendStatusJSON status201 $ object [ "data" .= customerJson ent ]

getApiCompaniesR :: Handler Value
getApiCompaniesR = do
    companies <- runDB $ selectList [] [Asc CompanyName, Asc CompanyId]
    returnJson $ object [ "items" .= map companyJson companies ]

postApiCompaniesR :: Handler Value
postApiCompaniesR = do
    req <- requireCheckJsonBody :: Handler CreateCompanyReq
    let cleanName = T.strip (ccorName req)
    when (T.null cleanName) $
        sendStatusJSON status400 $ object
            [ "errors" .= (["Company name is required."] :: [Text]) ]
    now <- liftIO getCurrentTime
    ent <- runDB $ insertEntity Company
        { companyName      = cleanName
        , companyEmail     = nonEmptyTrim (ccorEmail req)
        , companyDetails   = nonEmptyTrim (ccorDetails req)
        , companyIndustry  = nonEmptyTrim (ccorIndustry req)
        , companyWebsite   = nonEmptyTrim (ccorWebsite req)
        , companyKind      = nonEmptyTrim (ccorKind req)
        , companyCreatedAt = now
        , companyUpdatedAt = now
        }
    sendStatusJSON status201 $ object [ "data" .= companyJson ent ]

nonEmptyTrim :: Maybe Text -> Maybe Text
nonEmptyTrim Nothing = Nothing
nonEmptyTrim (Just t) =
    let s = T.strip t
    in if T.null s then Nothing else Just s

statusJson :: Entity TicketStatus -> Value
statusJson (Entity k v) = object
    [ "id"           .= fromSqlKey k
    , "code"         .= ticketStatusCode v
    , "name"         .= ticketStatusName v
    , "displayOrder" .= ticketStatusDisplayOrder v
    , "color"        .= ticketStatusColor v
    , "state"        .= ticketStatusState v
    ]

priorityJson :: Entity TicketPriority -> Value
priorityJson (Entity k v) = object
    [ "id"           .= fromSqlKey k
    , "name"         .= ticketPriorityName v
    , "displayOrder" .= ticketPriorityDisplayOrder v
    , "color"        .= ticketPriorityColor v
    ]

typeJson :: Entity TicketType -> Value
typeJson (Entity k v) = object
    [ "id"           .= fromSqlKey k
    , "name"         .= ticketTypeName v
    , "displayOrder" .= ticketTypeDisplayOrder v
    , "state"        .= ticketTypeState v
    ]

sourceJson :: Entity TicketSource -> Value
sourceJson (Entity k v) = object
    [ "id"   .= fromSqlKey k
    , "name" .= ticketSourceName v
    ]

inboxJson :: Entity Inbox -> Value
inboxJson (Entity k v) = object
    [ "id"   .= fromSqlKey k
    , "name" .= inboxName v
    ]

threadTypeJson :: Entity ThreadType -> Value
threadTypeJson (Entity k v) = object
    [ "id"               .= fromSqlKey k
    , "name"             .= threadTypeName v
    , "isDefaultVisible" .= threadTypeIsDefaultVisible v
    ]

agentJson :: Entity User -> Value
agentJson (Entity k v) = object
    [ "id"    .= fromSqlKey k
    , "name"  .= formatUserName v
    , "email" .= userEmail v
    , "role"  .= userRole v
    ]

customerJson :: Entity Customer -> Value
customerJson (Entity k v) = object
    [ "id"        .= fromSqlKey k
    , "name"      .= formatCustomerName v
    , "firstName" .= customerFirstName v
    , "lastName"  .= customerLastName v
    , "email"     .= customerEmail v
    , "jobTitle"  .= customerJobTitle v
    , "companyId" .= (fromSqlKey <$> customerCompanyId v)
    ]

companyJson :: Entity Company -> Value
companyJson (Entity k v) = object
    [ "id"       .= fromSqlKey k
    , "name"     .= companyName v
    , "email"    .= companyEmail v
    , "industry" .= companyIndustry v
    , "website"  .= companyWebsite v
    ]
