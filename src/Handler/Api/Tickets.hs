{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE RecordWildCards   #-}
module Handler.Api.Tickets
    ( getApiTicketsR
    , postApiTicketsR
    , getApiTicketR
    , patchApiTicketR
    , deleteApiTicketR
    , postApiTicketThreadsR
    ) where

import qualified Data.Map.Strict as Map
import qualified Data.Text as T
import qualified Data.Time.Calendar as Cal
import qualified Data.Time.Format as TimeFmt
import Database.Persist.Sql (PersistValue (..), Single (..), fromSqlKey, rawSql, toSqlKey)
import Handler.Api.Types
import Import
import Network.HTTP.Types.Status (status201, status204, status400, status404)

getApiTicketsR :: Handler Value
getApiTicketsR = do
    mTicketIdTxt <- lookupTrimParam "ticketId"
    mSubject     <- lookupTrimParam "subject"
    mBody        <- lookupTrimParam "body"
    mStatusTxt   <- lookupTrimParam "statusId"
    mPriorityTxt <- lookupTrimParam "priorityId"
    mInboxTxt    <- lookupTrimParam "inboxId"
    mDateTxt     <- lookupTrimParam "date"
    mIncludeAll  <- lookupTrimParam "includeAllThreads"
    mPageTxt     <- lookupTrimParam "page"
    mPerPageTxt  <- lookupTrimParam "perPage"

    mTicketId   <- parseOptionalInt64 "ticketId" mTicketIdTxt
    mStatusId   <- parseOptionalInt64 "statusId" mStatusTxt
    mPriorityId <- parseOptionalInt64 "priorityId" mPriorityTxt
    mInboxId    <- parseOptionalInt64 "inboxId" mInboxTxt
    mDate       <- parseOptionalDay "date" mDateTxt

    let includeAll = maybe False (\v -> T.toLower v `elem` ["true", "1", "yes"]) mIncludeAll
        page       = max 1 (fromMaybe 1 (mPageTxt >>= readMay))
        perPage    = min 100 $ max 1 (fromMaybe 20 (mPerPageTxt >>= readMay))
        offsetVal  = (page - 1) * perPage

        (whereClauses, params) = buildTicketWhere
            mTicketId mSubject mBody mStatusId mPriorityId mInboxId mDate includeAll

        whereSql =
            if null whereClauses
                then ""
                else " WHERE " <> T.intercalate " AND " whereClauses

        countSql = "SELECT COUNT(*)::int FROM ticket t" <> whereSql
        idsSql   = "SELECT t.id FROM ticket t"
                <> whereSql
                <> " ORDER BY t.created_at DESC, t.id DESC LIMIT ? OFFSET ?"

    (totalCount, summaries) <- runDB $ do
        countRows <- rawSql countSql params :: DB [Single Int]
        let cnt = case countRows of
                    (Single n : _) -> n
                    []             -> 0
        idRows <- rawSql idsSql (params ++ [PersistInt64 (fromIntegral perPage), PersistInt64 (fromIntegral offsetVal)]) :: DB [Single TicketId]
        let tids = map unSingle idRows
        items <- loadTicketSummaries tids
        return (cnt, items)

    returnJson PaginatedTicketsDto
        { ptCount   = totalCount
        , ptPage    = page
        , ptPerPage = perPage
        , ptItems   = summaries
        }

postApiTicketsR :: Handler Value
postApiTicketsR = do
    req <- requireCheckJsonBody :: Handler CreateTicketReq
    let subjectClean = T.strip (ctrSubject req)
    when (T.null subjectClean) $
        sendStatusJSON status400 $ object
            [ "errors" .= (["Ticket subject is required."] :: [Text]) ]

    now <- liftIO getCurrentTime
    let createdTime = fromMaybe now (ctrCreatedAt req)

    detail <- runDB $ do
        resolvedCustomerId <- case ctrCustomerId req of
            Just cid -> return $ Just (toSqlKey cid)
            Nothing ->
                let cEmail = nonEmptyTrim (ctrCustomerEmail req)
                    cFirst = nonEmptyTrim (ctrCustomerFirstName req)
                    cLast  = nonEmptyTrim (ctrCustomerLastName req)
                in if isJust cEmail || isJust cFirst || isJust cLast
                    then Just <$> insert Customer
                        { customerEmail     = cEmail
                        , customerFirstName = cFirst
                        , customerLastName  = cLast
                        , customerJobTitle  = Nothing
                        , customerCompanyId = Nothing
                        , customerPhone     = Nothing
                        , customerMobile    = Nothing
                        , customerAddress   = Nothing
                        , customerCreatedAt = now
                        , customerUpdatedAt = now
                        }
                    else return Nothing

        resolvedStatusId <- case ctrStatusId req of
            Just sid -> return $ Just (toSqlKey sid)
            Nothing  -> fmap entityKey <$> getBy (UniqueTicketStatusCode "active")

        resolvedPriorityId <- case ctrPriorityId req of
            Just pid -> return $ Just (toSqlKey pid)
            Nothing  -> fmap entityKey <$> getBy (UniqueTicketPriorityName "Normal")

        resolvedInboxId <- case ctrInboxId req of
            Just iid -> return $ Just (toSqlKey iid)
            Nothing  -> fmap entityKey <$> getBy (UniqueInboxName "Support")

        resolvedTypeId <- case ctrTypeId req of
            Just tid -> return $ Just (toSqlKey tid)
            Nothing  -> fmap entityKey <$> getBy (UniqueTicketTypeName "Question")

        resolvedSourceId <- case ctrSourceId req of
            Just sid -> return $ Just (toSqlKey sid)
            Nothing  -> fmap entityKey <$> getBy (UniqueTicketSourceName "Web")

        ticketId <- insert Ticket
            { ticketSubject            = subjectClean
            , ticketCustomerId         = resolvedCustomerId
            , ticketInboxId            = resolvedInboxId
            , ticketPriorityId         = resolvedPriorityId
            , ticketSourceId           = resolvedSourceId
            , ticketStatusId           = resolvedStatusId
            , ticketTypeId             = resolvedTypeId
            , ticketAssignedToId       = toSqlKey <$> ctrAssignedToId req
            , ticketMergedToTicketId   = Nothing
            , ticketSpamScore          = Nothing
            , ticketResponseTimeMins   = ctrResponseTimeMins req
            , ticketResolutionTimeMins = ctrResolutionTimeMins req
            , ticketCreatedAt          = createdTime
            , ticketUpdatedAt          = createdTime
            }

        let cleanTags = ordNub $ filter (not . T.null) $ map T.strip (ctrTags req)
        forM_ cleanTags $ \tg ->
            void $ insertBy (TicketTag ticketId tg)

        case nonEmptyTrim (ctrBody req) of
            Nothing -> return ()
            Just bodyTxt -> do
                msgTypeId <- fmap entityKey <$> getBy (UniqueThreadTypeName "Message")
                threadId <- insert TicketThread
                    { ticketThreadTicketId            = ticketId
                    , ticketThreadBody                = bodyTxt
                    , ticketThreadThreadTypeId        = msgTypeId
                    , ticketThreadStatusId            = resolvedStatusId
                    , ticketThreadAssignedToId        = toSqlKey <$> ctrAssignedToId req
                    , ticketThreadCreatedByCustomerId = resolvedCustomerId
                    , ticketThreadCreatedByUserId     = Nothing
                    , ticketThreadCreatedAt           = createdTime
                    , ticketThreadUpdatedAt           = createdTime
                    }
                insertAttachments threadId (ctrAttachments req)

        loadTicketDetail ticketId

    case detail of
        Nothing  -> sendStatusJSON status404 $ object [ "errors" .= (["Ticket not found after creation."] :: [Text]) ]
        Just dto -> sendStatusJSON status201 $ object [ "data" .= dto ]

getApiTicketR :: TicketId -> Handler Value
getApiTicketR ticketId = do
    mDetail <- runDB $ loadTicketDetail ticketId
    case mDetail of
        Nothing  -> sendStatusJSON status404 $ object [ "errors" .= (["Ticket not found."] :: [Text]) ]
        Just dto -> returnJson $ object [ "data" .= dto ]

patchApiTicketR :: TicketId -> Handler Value
patchApiTicketR ticketId = do
    req <- requireCheckJsonBody :: Handler UpdateTicketReq
    now <- liftIO getCurrentTime

    mDetail <- runDB $ do
        mExisting <- get ticketId
        case mExisting of
            Nothing -> return Nothing
            Just existing -> do
                let updates = catMaybes
                        [ (TicketSubject =.) <$> nonEmptyTrim (utrSubject req)
                        , (\sid -> TicketStatusId =. Just (toSqlKey sid)) <$> utrStatusId req
                        , (\pid -> TicketPriorityId =. Just (toSqlKey pid)) <$> utrPriorityId req
                        , (\tid -> TicketTypeId =. Just (toSqlKey tid)) <$> utrTypeId req
                        , (\sid -> TicketSourceId =. Just (toSqlKey sid)) <$> utrSourceId req
                        , (\iid -> TicketInboxId =. Just (toSqlKey iid)) <$> utrInboxId req
                        , (\mAid -> TicketAssignedToId =. (toSqlKey <$> mAid)) <$> utrAssignedToId req
                        , (\r -> TicketResponseTimeMins =. Just r) <$> utrResponseTimeMins req
                        , (\r -> TicketResolutionTimeMins =. Just r) <$> utrResolutionTimeMins req
                        ]
                update ticketId (updates ++ [TicketUpdatedAt =. now])

                case utrTags req of
                    Nothing -> return ()
                    Just newTags -> do
                        deleteWhere [TicketTagTicketId ==. ticketId]
                        let cleanTags = ordNub $ filter (not . T.null) $ map T.strip newTags
                        forM_ cleanTags $ \tg ->
                            void $ insertBy (TicketTag ticketId tg)

                -- Record a system event thread when status changes
                case utrStatusId req of
                    Just newSid | Just (toSqlKey newSid) /= ticketStatusId existing -> do
                        mNewStatus <- get (toSqlKey newSid :: TicketStatusId)
                        evTypeId <- fmap entityKey <$> getBy (UniqueThreadTypeName "EventInfo")
                        let statusLabel = maybe "updated" ticketStatusName mNewStatus
                        void $ insert TicketThread
                            { ticketThreadTicketId            = ticketId
                            , ticketThreadBody                = "Status changed to " <> statusLabel
                            , ticketThreadThreadTypeId        = evTypeId
                            , ticketThreadStatusId            = Just (toSqlKey newSid)
                            , ticketThreadAssignedToId        = ticketAssignedToId existing
                            , ticketThreadCreatedByCustomerId = Nothing
                            , ticketThreadCreatedByUserId     = Nothing
                            , ticketThreadCreatedAt           = now
                            , ticketThreadUpdatedAt           = now
                            }
                    _ -> return ()

                loadTicketDetail ticketId

    case mDetail of
        Nothing  -> sendStatusJSON status404 $ object [ "errors" .= (["Ticket not found."] :: [Text]) ]
        Just dto -> returnJson $ object [ "data" .= dto ]

deleteApiTicketR :: TicketId -> Handler Value
deleteApiTicketR ticketId = do
    existed <- runDB $ do
        mExisting <- get ticketId
        case mExisting of
            Nothing -> return False
            Just _ -> do
                threadEnts <- selectList [TicketThreadTicketId ==. ticketId] []
                let threadIds = map entityKey threadEnts
                unless (null threadIds) $
                    deleteWhere [ThreadAttachmentThreadId <-. threadIds]
                deleteWhere [TicketThreadTicketId ==. ticketId]
                deleteWhere [TicketTagTicketId ==. ticketId]
                updateWhere [TicketMergedToTicketId ==. Just ticketId] [TicketMergedToTicketId =. Nothing]
                delete ticketId
                return True
    if existed
        then sendStatusJSON status204 (object [])
        else sendStatusJSON status404 $ object [ "errors" .= (["Ticket not found."] :: [Text]) ]

postApiTicketThreadsR :: TicketId -> Handler Value
postApiTicketThreadsR ticketId = do
    req <- requireCheckJsonBody :: Handler CreateThreadReq
    let cleanBody = T.strip (cthrBody req)
    when (T.null cleanBody) $
        sendStatusJSON status400 $ object
            [ "errors" .= (["Thread body is required."] :: [Text]) ]

    now <- liftIO getCurrentTime
    mAuthUid <- maybeAuthId

    mResult <- runDB $ do
        mTicket <- get ticketId
        case mTicket of
            Nothing -> return Nothing
            Just _ -> do
                resolvedThreadTypeId <- case cthrThreadTypeId req of
                    Just ttid -> return $ Just (toSqlKey ttid)
                    Nothing -> case nonEmptyTrim (cthrThreadTypeName req) of
                        Just ttName -> fmap entityKey <$> getBy (UniqueThreadTypeName ttName)
                        Nothing     -> fmap entityKey <$> getBy (UniqueThreadTypeName "Message")

                let statusKey   = toSqlKey <$> cthrStatusId req
                    assignedKey = toSqlKey <$> cthrAssignedToId req
                    custKey     = toSqlKey <$> cthrCreatedByCustomerId req
                    userKey     = (toSqlKey <$> cthrCreatedByUserId req) <|> mAuthUid

                threadId <- insert TicketThread
                    { ticketThreadTicketId            = ticketId
                    , ticketThreadBody                = cleanBody
                    , ticketThreadThreadTypeId        = resolvedThreadTypeId
                    , ticketThreadStatusId            = statusKey
                    , ticketThreadAssignedToId        = assignedKey
                    , ticketThreadCreatedByCustomerId = custKey
                    , ticketThreadCreatedByUserId     = userKey
                    , ticketThreadCreatedAt           = now
                    , ticketThreadUpdatedAt           = now
                    }
                insertAttachments threadId (cthrAttachments req)

                let ticketUpdates = catMaybes
                        [ (\s -> TicketStatusId =. Just s) <$> statusKey
                        , (\a -> TicketAssignedToId =. Just a) <$> assignedKey
                        ] ++ [TicketUpdatedAt =. now]
                update ticketId ticketUpdates

                loadSingleThread threadId

    case mResult of
        Nothing  -> sendStatusJSON status404 $ object [ "errors" .= (["Ticket not found."] :: [Text]) ]
        Just dto -> sendStatusJSON status201 $ object [ "data" .= dto ]

-- | Build parameterized WHERE clauses for ticket search.
buildTicketWhere
    :: Maybe Int64
    -> Maybe Text
    -> Maybe Text
    -> Maybe Int64
    -> Maybe Int64
    -> Maybe Int64
    -> Maybe Cal.Day
    -> Bool
    -> ([Text], [PersistValue])
buildTicketWhere mTicketId mSubject mBody mStatusId mPriorityId mInboxId mDate includeAll =
    let parts = catMaybes
            [ (\tid -> ("t.id = ?", [PersistInt64 tid])) <$> mTicketId
            , (\subj ->
                ( "(to_tsvector('english', coalesce(t.subject, '')) @@ websearch_to_tsquery('english', ?) OR t.subject ILIKE ?)"
                , [PersistText subj, PersistText ("%" <> subj <> "%")]
                )) <$> mSubject
            , (\body ->
                let visClause =
                        if includeAll
                            then ""
                            else " AND COALESCE(tht.is_default_visible, TRUE) = TRUE"
                in
                ( "EXISTS (SELECT 1 FROM ticket_thread tt LEFT JOIN thread_type tht ON tht.id = tt.thread_type_id WHERE tt.ticket_id = t.id"
                  <> visClause
                  <> " AND (to_tsvector('english', coalesce(tt.body, '')) @@ websearch_to_tsquery('english', ?) OR tt.body ILIKE ?))"
                , [PersistText body, PersistText ("%" <> body <> "%")]
                )) <$> mBody
            , (\sid -> ("t.status_id = ?", [PersistInt64 sid])) <$> mStatusId
            , (\pid -> ("t.priority_id = ?", [PersistInt64 pid])) <$> mPriorityId
            , (\iid -> ("t.inbox_id = ?", [PersistInt64 iid])) <$> mInboxId
            , (\d ->
                ( "(t.created_at AT TIME ZONE 'UTC')::date = ?::date"
                , [PersistDay d]
                )) <$> mDate
            ]
    in (map fst parts, concatMap snd parts)

insertAttachments :: TicketThreadId -> [CreateAttachmentReq] -> DB ()
insertAttachments threadId atts =
    forM_ atts $ \a ->
        unless (T.null (T.strip (carName a))) $
            void $ insert ThreadAttachment
                { threadAttachmentThreadId = threadId
                , threadAttachmentName     = T.strip (carName a)
                , threadAttachmentUrl      = nonEmptyTrim (carUrl a)
                , threadAttachmentSize     = carSize a
                }

loadTicketSummaries :: [TicketId] -> DB [TicketSummaryDto]
loadTicketSummaries [] = return []
loadTicketSummaries tids = do
    ticketEnts <- selectList [TicketId <-. tids] []
    let ticketMap = Map.fromList [(entityKey e, entityVal e) | e <- ticketEnts]
        ordered   = mapMaybe (\tid -> fmap (\v -> (tid, v)) (Map.lookup tid ticketMap)) tids

    statusMap   <- entityMap <$> selectList [] []
    priorityMap <- entityMap <$> selectList [] []
    inboxMap    <- entityMap <$> selectList [] []

    let custIds = ordNub $ mapMaybe (ticketCustomerId . snd) ordered
        userIds = ordNub $ mapMaybe (ticketAssignedToId . snd) ordered

    custMap <- entityMap <$> if null custIds then return [] else selectList [CustomerId <-. custIds] []
    userMap <- entityMap <$> if null userIds then return [] else selectList [UserId <-. userIds] []

    return $ map (\(tid, t) -> toSummaryDto statusMap priorityMap inboxMap custMap userMap tid t) ordered

loadTicketDetail :: TicketId -> DB (Maybe TicketDetailDto)
loadTicketDetail tid = do
    mTicket <- get tid
    case mTicket of
        Nothing -> return Nothing
        Just t -> do
            statusMap     <- entityMap <$> selectList [] []
            priorityMap   <- entityMap <$> selectList [] []
            inboxMap      <- entityMap <$> selectList [] []
            typeMap       <- entityMap <$> selectList [] []
            sourceMap     <- entityMap <$> selectList [] []
            threadTypeMap <- entityMap <$> selectList [] []

            tagEnts    <- selectList [TicketTagTicketId ==. tid] [Asc TicketTagTag]
            threadEnts <- selectList [TicketThreadTicketId ==. tid] [Asc TicketThreadCreatedAt, Asc TicketThreadId]

            let threadIds = map entityKey threadEnts
            attEnts <- if null threadIds
                then return []
                else selectList [ThreadAttachmentThreadId <-. threadIds] [Asc ThreadAttachmentId]

            let attMap = Map.fromListWith (++)
                    [ (threadAttachmentThreadId v, [TicketAttachmentDto (fromSqlKey k) (threadAttachmentName v) (threadAttachmentUrl v) (threadAttachmentSize v)])
                    | Entity k v <- attEnts
                    ]

            let custIds = ordNub $ catMaybes (ticketCustomerId t : map (ticketThreadCreatedByCustomerId . entityVal) threadEnts)
                userIds = ordNub $ catMaybes
                    ( ticketAssignedToId t
                    : map (ticketThreadCreatedByUserId . entityVal) threadEnts
                    ++ map (ticketThreadAssignedToId . entityVal) threadEnts
                    )

            custMap <- entityMap <$> if null custIds then return [] else selectList [CustomerId <-. custIds] []
            userMap <- entityMap <$> if null userIds then return [] else selectList [UserId <-. userIds] []

            let summary = toSummaryDto statusMap priorityMap inboxMap custMap userMap tid t
                coreDto = TicketDetailCoreDto
                    { tdcSummary            = summary
                    , tdcMergedToTicketId   = fromSqlKey <$> ticketMergedToTicketId t
                    , tdcTypeId             = fromSqlKey <$> ticketTypeId t
                    , tdcTypeName           = fmap ticketTypeName (ticketTypeId t >>= (`Map.lookup` typeMap))
                    , tdcSourceId           = fromSqlKey <$> ticketSourceId t
                    , tdcSourceName         = fmap ticketSourceName (ticketSourceId t >>= (`Map.lookup` sourceMap))
                    , tdcResponseTimeMins   = ticketResponseTimeMins t
                    , tdcResolutionTimeMins = ticketResolutionTimeMins t
                    }
                threadDtos = map (toThreadDto threadTypeMap statusMap custMap userMap attMap) threadEnts

            return $ Just TicketDetailDto
                { tdTicket  = coreDto
                , tdTags    = map (ticketTagTag . entityVal) tagEnts
                , tdThreads = threadDtos
                }

loadSingleThread :: TicketThreadId -> DB (Maybe TicketThreadDto)
loadSingleThread thId = do
    mThread <- get thId
    case mThread of
        Nothing -> return Nothing
        Just th -> do
            statusMap     <- entityMap <$> selectList [] []
            threadTypeMap <- entityMap <$> selectList [] []
            attEnts       <- selectList [ThreadAttachmentThreadId ==. thId] [Asc ThreadAttachmentId]
            let attMap = Map.singleton thId
                    [ TicketAttachmentDto (fromSqlKey k) (threadAttachmentName v) (threadAttachmentUrl v) (threadAttachmentSize v)
                    | Entity k v <- attEnts
                    ]
            custMap <- case ticketThreadCreatedByCustomerId th of
                Nothing  -> return Map.empty
                Just cid -> maybe Map.empty (Map.singleton cid) <$> get cid
            let uIds = catMaybes [ticketThreadCreatedByUserId th, ticketThreadAssignedToId th]
            userMap <- entityMap <$> if null uIds then return [] else selectList [UserId <-. uIds] []
            return $ Just $ toThreadDto threadTypeMap statusMap custMap userMap attMap (Entity thId th)

toSummaryDto
    :: Map TicketStatusId TicketStatus
    -> Map TicketPriorityId TicketPriority
    -> Map InboxId Inbox
    -> Map CustomerId Customer
    -> Map UserId User
    -> TicketId
    -> Ticket
    -> TicketSummaryDto
toSummaryDto statusMap priorityMap inboxMap custMap userMap tid t =
    let mCust   = ticketCustomerId t >>= (`Map.lookup` custMap)
        mUser   = ticketAssignedToId t >>= (`Map.lookup` userMap)
        mStatus = ticketStatusId t >>= (`Map.lookup` statusMap)
        mPrio   = ticketPriorityId t >>= (`Map.lookup` priorityMap)
        mInbox  = ticketInboxId t >>= (`Map.lookup` inboxMap)
    in TicketSummaryDto
        { tsId             = fromSqlKey tid
        , tsSubject        = ticketSubject t
        , tsCreatedAt      = ticketCreatedAt t
        , tsUpdatedAt      = ticketUpdatedAt t
        , tsCustomerId     = fromSqlKey <$> ticketCustomerId t
        , tsCustomerName   = formatCustomerName <$> mCust
        , tsCustomerEmail  = mCust >>= customerEmail
        , tsAssignedToId   = fromSqlKey <$> ticketAssignedToId t
        , tsAssignedToName = formatUserName <$> mUser
        , tsStatusId       = fromSqlKey <$> ticketStatusId t
        , tsStatusCode     = ticketStatusCode <$> mStatus
        , tsStatusName     = ticketStatusName <$> mStatus
        , tsStatusColor    = ticketStatusColor <$> mStatus
        , tsPriorityId     = fromSqlKey <$> ticketPriorityId t
        , tsPriorityName   = ticketPriorityName <$> mPrio
        , tsPriorityColor  = ticketPriorityColor <$> mPrio
        , tsInboxId        = fromSqlKey <$> ticketInboxId t
        , tsInboxName      = inboxName <$> mInbox
        }

toThreadDto
    :: Map ThreadTypeId ThreadType
    -> Map TicketStatusId TicketStatus
    -> Map CustomerId Customer
    -> Map UserId User
    -> Map TicketThreadId [TicketAttachmentDto]
    -> Entity TicketThread
    -> TicketThreadDto
toThreadDto threadTypeMap statusMap custMap userMap attMap (Entity k th) =
    let mTt     = ticketThreadThreadTypeId th >>= (`Map.lookup` threadTypeMap)
        ttName  = maybe "Message" threadTypeName mTt
        isVis   = maybe True threadTypeIsDefaultVisible mTt
        mCust   = ticketThreadCreatedByCustomerId th >>= (`Map.lookup` custMap)
        mUser   = ticketThreadCreatedByUserId th >>= (`Map.lookup` userMap)
        (aType, aName, aEmail, aRole) = case (mCust, mUser, isVis) of
            (Just c, _, _) -> ("customer", formatCustomerName c, customerEmail c, Nothing)
            (_, Just u, _) -> ("agent", formatUserName u, userEmail u, Just (userRole u))
            (_, _, False)  -> ("system", "System", Nothing, Nothing)
            _              -> ("unknown", "System", Nothing, Nothing)
        mStName = fmap ticketStatusName (ticketThreadStatusId th >>= (`Map.lookup` statusMap))
        mAsName = fmap formatUserName (ticketThreadAssignedToId th >>= (`Map.lookup` userMap))
    in TicketThreadDto
        { ttId               = fromSqlKey k
        , ttThreadTypeId     = fromSqlKey <$> ticketThreadThreadTypeId th
        , ttThreadTypeName   = ttName
        , ttIsDefaultVisible = isVis
        , ttAuthorType       = aType
        , ttAuthorName       = aName
        , ttAuthorEmail      = aEmail
        , ttAuthorRole       = aRole
        , ttBody             = ticketThreadBody th
        , ttCreatedAt        = ticketThreadCreatedAt th
        , ttUpdatedAt        = ticketThreadUpdatedAt th
        , ttStatusName       = mStName
        , ttAssignedToName   = mAsName
        , ttAttachments      = fromMaybe [] (Map.lookup k attMap)
        }

entityMap :: Ord (Key a) => [Entity a] -> Map (Key a) a
entityMap ents = Map.fromList [(entityKey e, entityVal e) | e <- ents]

lookupTrimParam :: Text -> Handler (Maybe Text)
lookupTrimParam name = do
    mVal <- lookupGetParam name
    return $ nonEmptyTrim mVal

nonEmptyTrim :: Maybe Text -> Maybe Text
nonEmptyTrim Nothing = Nothing
nonEmptyTrim (Just t) =
    let s = T.strip t
    in if T.null s then Nothing else Just s

parseOptionalInt64 :: Text -> Maybe Text -> Handler (Maybe Int64)
parseOptionalInt64 _ Nothing = return Nothing
parseOptionalInt64 field (Just txt) =
    case readMay txt of
        Just n  -> return (Just n)
        Nothing -> sendStatusJSON status400 $ object
            [ "errors" .= ([field <> " must be a valid integer."] :: [Text]) ]

parseOptionalDay :: Text -> Maybe Text -> Handler (Maybe Cal.Day)
parseOptionalDay _ Nothing = return Nothing
parseOptionalDay field (Just txt) =
    case TimeFmt.parseTimeM True TimeFmt.defaultTimeLocale "%Y-%m-%d" (unpack txt) of
        Just d  -> return (Just d)
        Nothing -> sendStatusJSON status400 $ object
            [ "errors" .= ([field <> " must be formatted as YYYY-MM-DD."] :: [Text]) ]
