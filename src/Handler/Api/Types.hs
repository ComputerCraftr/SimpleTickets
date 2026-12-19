{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE RecordWildCards   #-}
module Handler.Api.Types
    ( TicketSummaryDto (..)
    , TicketDetailCoreDto (..)
    , TicketAttachmentDto (..)
    , TicketThreadDto (..)
    , TicketDetailDto (..)
    , PaginatedTicketsDto (..)
    , CreateAttachmentReq (..)
    , CreateTicketReq (..)
    , UpdateTicketReq (..)
    , CreateThreadReq (..)
    , CreateCustomerReq (..)
    , CreateCompanyReq (..)
    , CalendarDayStatDto (..)
    , CalendarSummaryDto (..)
    , CalendarStatsDto (..)
    , formatCustomerName
    , formatUserName
    ) where

import Data.Aeson ((.!=), (.:), (.:?), withObject)
import qualified Data.Text as T
import Import

data TicketSummaryDto = TicketSummaryDto
    { tsId             :: Int64
    , tsSubject        :: Text
    , tsCreatedAt      :: UTCTime
    , tsUpdatedAt      :: UTCTime
    , tsCustomerId     :: Maybe Int64
    , tsCustomerName   :: Maybe Text
    , tsCustomerEmail  :: Maybe Text
    , tsAssignedToId   :: Maybe Int64
    , tsAssignedToName :: Maybe Text
    , tsStatusId       :: Maybe Int64
    , tsStatusCode     :: Maybe Text
    , tsStatusName     :: Maybe Text
    , tsStatusColor    :: Maybe Text
    , tsPriorityId     :: Maybe Int64
    , tsPriorityName   :: Maybe Text
    , tsPriorityColor  :: Maybe Text
    , tsInboxId        :: Maybe Int64
    , tsInboxName      :: Maybe Text
    } deriving (Show, Eq)

instance ToJSON TicketSummaryDto where
    toJSON TicketSummaryDto {..} = object
        [ "id"             .= tsId
        , "subject"        .= tsSubject
        , "createdAt"      .= tsCreatedAt
        , "updatedAt"      .= tsUpdatedAt
        , "customerId"     .= tsCustomerId
        , "customerName"   .= tsCustomerName
        , "customerEmail"  .= tsCustomerEmail
        , "assignedToId"   .= tsAssignedToId
        , "assignedToName" .= tsAssignedToName
        , "statusId"       .= tsStatusId
        , "statusCode"     .= tsStatusCode
        , "statusName"     .= tsStatusName
        , "statusColor"    .= tsStatusColor
        , "priorityId"     .= tsPriorityId
        , "priorityName"   .= tsPriorityName
        , "priorityColor"  .= tsPriorityColor
        , "inboxId"        .= tsInboxId
        , "inboxName"      .= tsInboxName
        ]

data TicketDetailCoreDto = TicketDetailCoreDto
    { tdcSummary            :: TicketSummaryDto
    , tdcMergedToTicketId   :: Maybe Int64
    , tdcTypeId             :: Maybe Int64
    , tdcTypeName           :: Maybe Text
    , tdcSourceId           :: Maybe Int64
    , tdcSourceName         :: Maybe Text
    , tdcResponseTimeMins   :: Maybe Int
    , tdcResolutionTimeMins :: Maybe Int
    } deriving (Show, Eq)

instance ToJSON TicketDetailCoreDto where
    toJSON TicketDetailCoreDto {..} =
        let TicketSummaryDto {..} = tdcSummary
        in object
            [ "id"                 .= tsId
            , "subject"            .= tsSubject
            , "createdAt"          .= tsCreatedAt
            , "updatedAt"          .= tsUpdatedAt
            , "customerId"         .= tsCustomerId
            , "customerName"       .= tsCustomerName
            , "customerEmail"      .= tsCustomerEmail
            , "assignedToId"       .= tsAssignedToId
            , "assignedToName"     .= tsAssignedToName
            , "statusId"           .= tsStatusId
            , "statusCode"         .= tsStatusCode
            , "statusName"         .= tsStatusName
            , "statusColor"        .= tsStatusColor
            , "priorityId"         .= tsPriorityId
            , "priorityName"       .= tsPriorityName
            , "priorityColor"      .= tsPriorityColor
            , "inboxId"            .= tsInboxId
            , "inboxName"          .= tsInboxName
            , "mergedToTicketID"   .= tdcMergedToTicketId
            , "typeId"             .= tdcTypeId
            , "typeName"           .= tdcTypeName
            , "sourceId"           .= tdcSourceId
            , "sourceName"         .= tdcSourceName
            , "responseTimeMins"   .= tdcResponseTimeMins
            , "resolutionTimeMins" .= tdcResolutionTimeMins
            ]

data TicketAttachmentDto = TicketAttachmentDto
    { taId   :: Int64
    , taName :: Text
    , taUrl  :: Maybe Text
    , taSize :: Maybe Int64
    } deriving (Show, Eq)

instance ToJSON TicketAttachmentDto where
    toJSON TicketAttachmentDto {..} = object
        [ "id"   .= taId
        , "name" .= taName
        , "url"  .= taUrl
        , "size" .= taSize
        ]

data TicketThreadDto = TicketThreadDto
    { ttId               :: Int64
    , ttThreadTypeId     :: Maybe Int64
    , ttThreadTypeName   :: Text
    , ttIsDefaultVisible :: Bool
    , ttAuthorType       :: Text
    , ttAuthorName       :: Text
    , ttAuthorEmail      :: Maybe Text
    , ttAuthorRole       :: Maybe Text
    , ttBody             :: Text
    , ttCreatedAt        :: UTCTime
    , ttUpdatedAt        :: UTCTime
    , ttStatusName       :: Maybe Text
    , ttAssignedToName   :: Maybe Text
    , ttAttachments      :: [TicketAttachmentDto]
    } deriving (Show, Eq)

instance ToJSON TicketThreadDto where
    toJSON TicketThreadDto {..} = object
        [ "id"               .= ttId
        , "threadTypeId"     .= ttThreadTypeId
        , "threadTypeName"   .= ttThreadTypeName
        , "isDefaultVisible" .= ttIsDefaultVisible
        , "authorType"       .= ttAuthorType
        , "authorName"       .= ttAuthorName
        , "authorEmail"      .= ttAuthorEmail
        , "authorRole"       .= ttAuthorRole
        , "body"             .= ttBody
        , "createdAt"        .= ttCreatedAt
        , "updatedAt"        .= ttUpdatedAt
        , "statusName"       .= ttStatusName
        , "assignedToName"   .= ttAssignedToName
        , "attachments"      .= ttAttachments
        ]

data TicketDetailDto = TicketDetailDto
    { tdTicket  :: TicketDetailCoreDto
    , tdTags    :: [Text]
    , tdThreads :: [TicketThreadDto]
    } deriving (Show, Eq)

instance ToJSON TicketDetailDto where
    toJSON TicketDetailDto {..} = object
        [ "ticket"  .= tdTicket
        , "tags"    .= tdTags
        , "threads" .= tdThreads
        ]

data PaginatedTicketsDto = PaginatedTicketsDto
    { ptCount   :: Int
    , ptPage    :: Int
    , ptPerPage :: Int
    , ptItems   :: [TicketSummaryDto]
    } deriving (Show, Eq)

instance ToJSON PaginatedTicketsDto where
    toJSON PaginatedTicketsDto {..} = object
        [ "count"   .= ptCount
        , "page"    .= ptPage
        , "perPage" .= ptPerPage
        , "items"   .= ptItems
        ]

data CreateAttachmentReq = CreateAttachmentReq
    { carName :: Text
    , carUrl  :: Maybe Text
    , carSize :: Maybe Int64
    } deriving (Show, Eq)

instance FromJSON CreateAttachmentReq where
    parseJSON = withObject "CreateAttachmentReq" $ \o ->
        CreateAttachmentReq
            <$> o .:  "name"
            <*> o .:? "url"
            <*> o .:? "size"

data CreateTicketReq = CreateTicketReq
    { ctrSubject            :: Text
    , ctrBody               :: Maybe Text
    , ctrCustomerId         :: Maybe Int64
    , ctrCustomerFirstName  :: Maybe Text
    , ctrCustomerLastName   :: Maybe Text
    , ctrCustomerEmail      :: Maybe Text
    , ctrInboxId            :: Maybe Int64
    , ctrPriorityId         :: Maybe Int64
    , ctrStatusId           :: Maybe Int64
    , ctrTypeId             :: Maybe Int64
    , ctrSourceId           :: Maybe Int64
    , ctrAssignedToId       :: Maybe Int64
    , ctrResponseTimeMins   :: Maybe Int
    , ctrResolutionTimeMins :: Maybe Int
    , ctrCreatedAt          :: Maybe UTCTime
    , ctrTags               :: [Text]
    , ctrAttachments        :: [CreateAttachmentReq]
    } deriving (Show, Eq)

instance FromJSON CreateTicketReq where
    parseJSON = withObject "CreateTicketReq" $ \o ->
        CreateTicketReq
            <$> o .:  "subject"
            <*> o .:? "body"
            <*> o .:? "customerId"
            <*> o .:? "customerFirstName"
            <*> o .:? "customerLastName"
            <*> o .:? "customerEmail"
            <*> o .:? "inboxId"
            <*> o .:? "priorityId"
            <*> o .:? "statusId"
            <*> o .:? "typeId"
            <*> o .:? "sourceId"
            <*> o .:? "assignedToId"
            <*> o .:? "responseTimeMins"
            <*> o .:? "resolutionTimeMins"
            <*> o .:? "createdAt"
            <*> o .:? "tags"        .!= []
            <*> o .:? "attachments" .!= []

data UpdateTicketReq = UpdateTicketReq
    { utrSubject            :: Maybe Text
    , utrStatusId           :: Maybe Int64
    , utrPriorityId         :: Maybe Int64
    , utrTypeId             :: Maybe Int64
    , utrSourceId           :: Maybe Int64
    , utrInboxId            :: Maybe Int64
    , utrAssignedToId       :: Maybe (Maybe Int64)
    , utrResponseTimeMins   :: Maybe Int
    , utrResolutionTimeMins :: Maybe Int
    , utrTags               :: Maybe [Text]
    } deriving (Show, Eq)

instance FromJSON UpdateTicketReq where
    parseJSON = withObject "UpdateTicketReq" $ \o ->
        UpdateTicketReq
            <$> o .:? "subject"
            <*> o .:? "statusId"
            <*> o .:? "priorityId"
            <*> o .:? "typeId"
            <*> o .:? "sourceId"
            <*> o .:? "inboxId"
            <*> o .:? "assignedToId"
            <*> o .:? "responseTimeMins"
            <*> o .:? "resolutionTimeMins"
            <*> o .:? "tags"

data CreateThreadReq = CreateThreadReq
    { cthrBody                :: Text
    , cthrThreadTypeId        :: Maybe Int64
    , cthrThreadTypeName      :: Maybe Text
    , cthrStatusId            :: Maybe Int64
    , cthrAssignedToId        :: Maybe Int64
    , cthrCreatedByCustomerId :: Maybe Int64
    , cthrCreatedByUserId     :: Maybe Int64
    , cthrAttachments         :: [CreateAttachmentReq]
    } deriving (Show, Eq)

instance FromJSON CreateThreadReq where
    parseJSON = withObject "CreateThreadReq" $ \o ->
        CreateThreadReq
            <$> o .:  "body"
            <*> o .:? "threadTypeId"
            <*> o .:? "threadTypeName"
            <*> o .:? "statusId"
            <*> o .:? "assignedToId"
            <*> o .:? "createdByCustomerId"
            <*> o .:? "createdByUserId"
            <*> o .:? "attachments" .!= []

data CreateCustomerReq = CreateCustomerReq
    { ccrEmail     :: Maybe Text
    , ccrFirstName :: Maybe Text
    , ccrLastName  :: Maybe Text
    , ccrJobTitle  :: Maybe Text
    , ccrCompanyId :: Maybe Int64
    , ccrPhone     :: Maybe Text
    , ccrMobile    :: Maybe Text
    , ccrAddress   :: Maybe Text
    } deriving (Show, Eq)

instance FromJSON CreateCustomerReq where
    parseJSON = withObject "CreateCustomerReq" $ \o ->
        CreateCustomerReq
            <$> o .:? "email"
            <*> o .:? "firstName"
            <*> o .:? "lastName"
            <*> o .:? "jobTitle"
            <*> o .:? "companyId"
            <*> o .:? "phone"
            <*> o .:? "mobile"
            <*> o .:? "address"

data CreateCompanyReq = CreateCompanyReq
    { ccorName     :: Text
    , ccorEmail    :: Maybe Text
    , ccorDetails  :: Maybe Text
    , ccorIndustry :: Maybe Text
    , ccorWebsite  :: Maybe Text
    , ccorKind     :: Maybe Text
    } deriving (Show, Eq)

instance FromJSON CreateCompanyReq where
    parseJSON = withObject "CreateCompanyReq" $ \o ->
        CreateCompanyReq
            <$> o .:  "name"
            <*> o .:? "email"
            <*> o .:? "details"
            <*> o .:? "industry"
            <*> o .:? "website"
            <*> o .:? "kind"

data CalendarDayStatDto = CalendarDayStatDto
    { cdsDate                  :: Text
    , cdsTotalCreated          :: Int
    , cdsOpenCount             :: Int
    , cdsResolvedCount         :: Int
    , cdsHighPriorityCount     :: Int
    , cdsAvgResponseTimeMins   :: Maybe Int
    , cdsAvgResolutionTimeMins :: Maybe Int
    } deriving (Show, Eq)

instance ToJSON CalendarDayStatDto where
    toJSON CalendarDayStatDto {..} = object
        [ "date"                  .= cdsDate
        , "totalCreated"          .= cdsTotalCreated
        , "openCount"             .= cdsOpenCount
        , "resolvedCount"         .= cdsResolvedCount
        , "highPriorityCount"     .= cdsHighPriorityCount
        , "avgResponseTimeMins"   .= cdsAvgResponseTimeMins
        , "avgResolutionTimeMins" .= cdsAvgResolutionTimeMins
        ]

data CalendarSummaryDto = CalendarSummaryDto
    { csTotalTickets          :: Int
    , csOpenTickets           :: Int
    , csResolvedTickets       :: Int
    , csHighPriorityTickets   :: Int
    , csAvgResponseTimeMins   :: Maybe Int
    , csAvgResolutionTimeMins :: Maybe Int
    , csBusiestDate           :: Maybe Text
    , csBusiestDayCount       :: Int
    } deriving (Show, Eq)

instance ToJSON CalendarSummaryDto where
    toJSON CalendarSummaryDto {..} = object
        [ "totalTickets"          .= csTotalTickets
        , "openTickets"           .= csOpenTickets
        , "resolvedTickets"       .= csResolvedTickets
        , "highPriorityTickets"   .= csHighPriorityTickets
        , "avgResponseTimeMins"   .= csAvgResponseTimeMins
        , "avgResolutionTimeMins" .= csAvgResolutionTimeMins
        , "busiestDate"           .= csBusiestDate
        , "busiestDayCount"       .= csBusiestDayCount
        ]

data CalendarStatsDto = CalendarStatsDto
    { cstStartDate :: Text
    , cstEndDate   :: Text
    , cstSummary   :: CalendarSummaryDto
    , cstDays      :: [CalendarDayStatDto]
    } deriving (Show, Eq)

instance ToJSON CalendarStatsDto where
    toJSON CalendarStatsDto {..} = object
        [ "startDate" .= cstStartDate
        , "endDate"   .= cstEndDate
        , "summary"   .= cstSummary
        , "days"      .= cstDays
        ]

formatCustomerName :: Customer -> Text
formatCustomerName c =
    let full = T.strip $ T.unwords $ catMaybes [customerFirstName c, customerLastName c]
    in if not (T.null full)
        then full
        else fromMaybe "Unnamed Customer" (customerEmail c)

formatUserName :: User -> Text
formatUserName u =
    let full = T.strip $ T.unwords $ catMaybes [userFirstName u, userLastName u]
    in if not (T.null full)
        then full
        else fromMaybe (userIdent u) (userEmail u)
