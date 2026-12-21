{-# LANGUAGE FlexibleContexts #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE RankNTypes #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Handler.Api.Meta (
    getApiHealthR,
    getApiMetaR,
    getApiCustomersR,
    postApiCustomersR,
    getApiCompaniesR,
    postApiCompaniesR,
) where

import qualified Auth.Permissions as Perm
import Auth.RBAC
import Data.Aeson (withObject, (.!=), (.:?))
import qualified Data.Map.Strict as Map
import qualified Data.Text as T
import qualified Database.Defaults as Defaults
import Database.Persist.Sql (Single (..), fromSqlKey, rawSql, toSqlKey)
import Handler.Api.Admin (addressEntityJson, formatAddressSummary, siteLocationRichJson)
import Import

data CreateCustomerUserReq = CreateCustomerUserReq
    { ccurEmail :: Text
    , ccurFirstName :: Text
    , ccurLastName :: Text
    , ccurJobTitle :: Maybe Text
    , ccurPhone :: Maybe Text
    , ccurCompanyId :: Maybe Int64
    , ccurSiteLocationIds :: [Int64]
    }

instance FromJSON CreateCustomerUserReq where
    parseJSON = withObject "CreateCustomerUserReq" $ \o ->
        CreateCustomerUserReq
            <$> o
            .: "email"
            <*> o
            .: "firstName"
            <*> o
            .: "lastName"
            <*> o
            .:? "jobTitle"
            <*> o
            .:? "phone"
            <*> o
            .:? "companyId"
            <*> o
            .:? "siteLocationIds"
            .!= []

data CreateCompanyAddressInput = CreateCompanyAddressInput
    { ccaiLine1 :: Text
    , ccaiLine2 :: Maybe Text
    , ccaiCity :: Text
    , ccaiState :: Maybe Text
    , ccaiPostalCode :: Maybe Text
    , ccaiCountry :: Maybe Text
    , ccaiTimezone :: Maybe Text
    }

instance FromJSON CreateCompanyAddressInput where
    parseJSON = withObject "CreateCompanyAddressInput" $ \o ->
        CreateCompanyAddressInput
            <$> o
            .: "line1"
            <*> o
            .:? "line2"
            <*> o
            .: "city"
            <*> o
            .:? "state"
            <*> o
            .:? "postalCode"
            <*> o
            .:? "country"
            <*> o
            .:? "timezone"

data CreateCompanyReq = CreateCompanyReq
    { ccorName :: Text
    , ccorEmail :: Maybe Text
    , ccorDetails :: Maybe Text
    , ccorIndustry :: Maybe Text
    , ccorWebsite :: Maybe Text
    , ccorKind :: Maybe Text
    , ccorPrimaryAddress :: Maybe CreateCompanyAddressInput
    }

instance FromJSON CreateCompanyReq where
    parseJSON = withObject "CreateCompanyReq" $ \o ->
        CreateCompanyReq
            <$> o
            .: "name"
            <*> o
            .:? "email"
            <*> o
            .:? "details"
            <*> o
            .:? "industry"
            <*> o
            .:? "website"
            <*> o
            .:? "kind"
            <*> o
            .:? "primaryAddress"

getApiHealthR :: Handler Value
getApiHealthR = do
    rows <- runDB (rawSql "SELECT 1" [] :: DB [Single Int])
    returnJson
        $ object
            [ "status" .= ("ok" :: Text)
            , "service" .= ("simple-tickets" :: Text)
            , "db" .= (not (null rows))
            ]

getApiMetaR :: Handler Value
getApiMetaR = do
    ctx <- requireAuthContext
    let canSeeCustomers = hasPerm Perm.viewAllTickets ctx || hasPerm Perm.manageCustomers ctx

    ( statuses
        , priorities
        , types
        , sources
        , inboxes
        , threadTypes
        , sitesJson
        , compsJson
        , agentsJson
        , customersJson
        ) <- runDB $ do
        ss <- selectList [] [Asc TicketStatusDisplayOrder, Asc TicketStatusId]
        ps <- selectList [] [Asc TicketPriorityDisplayOrder, Asc TicketPriorityId]
        ts <- selectList [] [Asc TicketTypeDisplayOrder, Asc TicketTypeId]
        srcs <- selectList [] [Asc TicketSourceId]
        ibs <- selectList [] [Asc InboxId]
        tts <- selectList [] [Asc ThreadTypeId]
        sites <- selectList [SiteLocationIsActive ==. True] [Asc SiteLocationName, Asc SiteLocationId]
        comps <- selectList [] [Asc CompanyName, Asc CompanyId]
        addrs <- selectList [] []
        members <- membershipMap
        roles <- selectList [] []
        users <- selectList [UserIsActive ==. True] [Asc UserLastName, Asc UserFirstName, Asc UserId]

        let compMap = Map.fromList [(entityKey c, entityVal c) | c <- comps]
            addrMap = Map.fromList [(entityKey a, entityVal a) | a <- addrs]
            roleMap = Map.fromList [(entityKey r, entityVal r) | r <- roles]
            codes u =
                mapMaybe
                    (fmap roleCode . (\k -> Map.lookup k roleMap))
                    (Map.findWithDefault [] (entityKey u) members)
            staffUsers = filter (any (\c -> c `elem` Defaults.staffRoleCodes) . codes) users
            custUsers = if canSeeCustomers then filter (elem Defaults.customerRoleCode . codes) users else []
            sJson = map (\s -> siteLocationRichJson s compMap addrMap) sites
            cJson = map (\c -> companyMetaJson c addrMap) comps
            aJson = map (\u -> userLookupJson roleMap u members compMap) staffUsers
            uJson = map (\u -> userLookupJson roleMap u members compMap) custUsers

        return (ss, ps, ts, srcs, ibs, tts, sJson, cJson, aJson, uJson)

    returnJson
        $ object
            [ "statuses" .= map statusJson statuses
            , "priorities" .= map priorityJson priorities
            , "types" .= map ticketTypeJson types
            , "sources" .= map sourceJson sources
            , "inboxes" .= map inboxJson inboxes
            , "threadTypes" .= map threadTypeJson threadTypes
            , "siteLocations" .= sitesJson
            , "companies" .= compsJson
            , "agents" .= agentsJson
            , "customers" .= customersJson
            ]

getApiCustomersR :: Handler Value
getApiCustomersR = do
    void $ requireAnyPermission [Perm.manageCustomers, Perm.viewAllTickets]
    items <- runDB $ do
        mCustRole <- getBy (UniqueRoleCode Defaults.customerRoleCode)
        case mCustRole of
            Nothing -> return []
            Just (Entity custRid _) -> do
                roles <- entityMap <$> selectList [] []
                roleMap <- membershipMap
                compMap <- entityMap <$> selectList [] []
                links <- selectList [MembershipRoleId ==. custRid] []
                users <-
                    selectList
                        [UserId <-. map (membershipUserId . entityVal) links]
                        [Asc UserLastName, Asc UserFirstName, Asc UserId]
                return $ map (\u -> userLookupJson roles u roleMap compMap) users
    returnJson $ object ["items" .= items]

postApiCustomersR :: Handler Value
postApiCustomersR = do
    void $ requirePermission Perm.manageCustomers
    req <- requireCheckJsonBody :: Handler CreateCustomerUserReq
    let emailClean = T.toLower $ T.strip (ccurEmail req)
        firstClean = T.strip (ccurFirstName req)
        lastClean = T.strip (ccurLastName req)
    when (T.null emailClean || not ("@" `T.isInfixOf` emailClean) || T.null firstClean)
        $ sendStatusJSON status400
        $ object
            ["errors" .= (["Customer first name and valid email address are required."] :: [Text])]

    now <- liftIO getCurrentTime
    res <- runDB $ do
        mDup <- getBy (UniqueUserEmail emailClean)
        case mDup of
            Just _ -> return $ Left (status409, "A user with this email already exists." :: Text)
            Nothing -> do
                mCustRole <- getBy (UniqueRoleCode Defaults.customerRoleCode)
                case mCustRole of
                    Nothing -> return $ Left (status400, "Customer role is not configured.")
                    Just (Entity custRid _) -> do
                        uid <-
                            insertAccount
                                [custRid]
                                User
                                    { userIdent = emailClean
                                    , userEmail = emailClean
                                    , userFirstName = firstClean
                                    , userLastName = lastClean
                                    , userJobTitle = nonEmptyTrim (ccurJobTitle req)
                                    , userPhone = nonEmptyTrim (ccurPhone req)
                                    , userMobile = Nothing
                                    , userAvatarUrl = Nothing
                                    , userPassword = Nothing
                                    , userCompanyId = toSqlKey <$> ccurCompanyId req
                                    , userAddressId = Nothing
                                    , userIsActive = True
                                    , userCreatedAt = now
                                    , userUpdatedAt = now
                                    }
                        let siteIds = ordNub (ccurSiteLocationIds req)
                        forM_ (zip [0 :: Int ..] siteIds) $ \(idx, sid) -> do
                            let sk = toSqlKey sid :: SiteLocationId
                            mS <- get sk
                            when (isJust mS)
                                $ void
                                $ insertBy (UserSiteLocation uid sk (idx == 0))
                        roles <- entityMap <$> selectList [] []
                        roleMap <- membershipMap
                        compMap <- entityMap <$> selectList [] []
                        ent <- getJustEntity uid
                        return $ Right (userLookupJson roles ent roleMap compMap)

    case res of
        Left (st, errMsg) -> sendStatusJSON st $ object ["errors" .= ([errMsg] :: [Text])]
        Right val -> sendStatusJSON status201 $ object ["data" .= val]

getApiCompaniesR :: Handler Value
getApiCompaniesR = do
    void $ requireAuthContext
    items <- runDB $ do
        comps <- selectList [] [Asc CompanyName, Asc CompanyId]
        addrMap <- entityMap <$> selectList [] []
        return $ map (\c -> companyMetaJson c addrMap) comps
    returnJson $ object ["items" .= items]

postApiCompaniesR :: Handler Value
postApiCompaniesR = do
    void $ requirePermission Perm.manageSites
    req <- requireCheckJsonBody :: Handler CreateCompanyReq
    let cleanName = T.strip (ccorName req)
    when (T.null cleanName)
        $ sendStatusJSON status400
        $ object
            ["errors" .= (["Company name is required."] :: [Text])]

    now <- liftIO getCurrentTime
    res <- runDB $ do
        mDup <- getBy (UniqueCompanyName cleanName)
        case mDup of
            Just _ -> return $ Left (status409, "A company with this name already exists." :: Text)
            Nothing -> do
                mAddrEnt <- case ccorPrimaryAddress req of
                    Nothing -> return Nothing
                    Just ai -> do
                        aid <-
                            insert
                                Address
                                    { addressLine1 = T.strip (ccaiLine1 ai)
                                    , addressLine2 = nonEmptyTrim (ccaiLine2 ai)
                                    , addressCity = T.strip (ccaiCity ai)
                                    , addressState = nonEmptyTrim (ccaiState ai)
                                    , addressPostalCode = nonEmptyTrim (ccaiPostalCode ai)
                                    , addressCountry = fromMaybe "US" (nonEmptyTrim (ccaiCountry ai))
                                    , addressTimezone = fromMaybe "UTC" (nonEmptyTrim (ccaiTimezone ai))
                                    , addressCreatedAt = now
                                    , addressUpdatedAt = now
                                    }
                        fmap (Entity aid) <$> get aid
                ent <-
                    insertEntity
                        Company
                            { companyName = cleanName
                            , companyEmail = nonEmptyTrim (ccorEmail req)
                            , companyDetails = nonEmptyTrim (ccorDetails req)
                            , companyIndustry = nonEmptyTrim (ccorIndustry req)
                            , companyWebsite = nonEmptyTrim (ccorWebsite req)
                            , companyKind = nonEmptyTrim (ccorKind req)
                            , companyPrimaryAddressId = entityKey <$> mAddrEnt
                            , companyCreatedAt = now
                            , companyUpdatedAt = now
                            }
                let addrMap = maybe Map.empty (\(Entity k v) -> Map.singleton k v) mAddrEnt
                return $ Right (companyMetaJson ent addrMap)

    case res of
        Left (st, errMsg) -> sendStatusJSON st $ object ["errors" .= ([errMsg] :: [Text])]
        Right val -> sendStatusJSON status201 $ object ["data" .= val]

nonEmptyTrim :: Maybe Text -> Maybe Text
nonEmptyTrim Nothing = Nothing
nonEmptyTrim (Just t) =
    let s = T.strip t
     in if T.null s then Nothing else Just s

entityMap :: (Ord (Key a)) => [Entity a] -> Map (Key a) a
entityMap ents = Map.fromList [(entityKey e, entityVal e) | e <- ents]

statusJson :: Entity TicketStatus -> Value
statusJson (Entity k v) =
    object
        [ "id" .= fromSqlKey k
        , "code" .= ticketStatusCode v
        , "name" .= ticketStatusName v
        , "displayOrder" .= ticketStatusDisplayOrder v
        , "color" .= ticketStatusColor v
        , "state" .= ticketStatusState v
        ]

priorityJson :: Entity TicketPriority -> Value
priorityJson (Entity k v) =
    object
        [ "id" .= fromSqlKey k
        , "name" .= ticketPriorityName v
        , "displayOrder" .= ticketPriorityDisplayOrder v
        , "color" .= ticketPriorityColor v
        ]

ticketTypeJson :: Entity TicketType -> Value
ticketTypeJson (Entity k v) =
    object
        [ "id" .= fromSqlKey k
        , "name" .= ticketTypeName v
        , "displayOrder" .= ticketTypeDisplayOrder v
        , "state" .= ticketTypeState v
        ]

sourceJson :: Entity TicketSource -> Value
sourceJson (Entity k v) =
    object
        [ "id" .= fromSqlKey k
        , "name" .= ticketSourceName v
        ]

inboxJson :: Entity Inbox -> Value
inboxJson (Entity k v) =
    object
        [ "id" .= fromSqlKey k
        , "name" .= inboxName v
        ]

threadTypeJson :: Entity ThreadType -> Value
threadTypeJson (Entity k v) =
    object
        [ "id" .= fromSqlKey k
        , "name" .= threadTypeName v
        , "isDefaultVisible" .= threadTypeIsDefaultVisible v
        ]

userLookupJson ::
    Map RoleId Role -> Entity User -> Map UserId [RoleId] -> Map CompanyId Company -> Value
userLookupJson roles (Entity k v) roleMap compMap =
    object
        [ "id" .= fromSqlKey k
        , "name" .= formatFullName v
        , "firstName" .= userFirstName v
        , "lastName" .= userLastName v
        , "email" .= userEmail v
        , "jobTitle" .= userJobTitle v
        , "roleIds" .= Map.lookup k roleMap
        , "roleCode" .= fmap roleCode (Map.lookup k roleMap >>= headMay >>= (\rid -> Map.lookup rid roles))
        , "companyId" .= (fromSqlKey <$> userCompanyId v)
        , "companyName" .= fmap companyName (userCompanyId v >>= (`Map.lookup` compMap))
        ]

companyMetaJson :: Entity Company -> Map AddressId Address -> Value
companyMetaJson (Entity k v) addrMap =
    let mAddr = companyPrimaryAddressId v >>= (\aid -> fmap (Entity aid) (Map.lookup aid addrMap))
     in object
            [ "id" .= fromSqlKey k
            , "name" .= companyName v
            , "email" .= companyEmail v
            , "industry" .= companyIndustry v
            , "website" .= companyWebsite v
            , "kind" .= companyKind v
            , "primaryAddress" .= fmap addressEntityJson mAddr
            , "addressSummary" .= fmap (formatAddressSummary . entityVal) mAddr
            ]
