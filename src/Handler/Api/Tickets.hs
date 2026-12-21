{-# LANGUAGE FlexibleContexts #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE RankNTypes #-}
{-# LANGUAGE NoImplicitPrelude #-}

module Handler.Api.Tickets (
    getApiTicketsR,
    postApiTicketsR,
    getApiTicketR,
    patchApiTicketR,
    deleteApiTicketR,
    postApiTicketThreadsR,
) where

import qualified Auth.Permissions as Perm
import Auth.RBAC
import qualified Data.Map.Strict as Map
import qualified Data.Text as T
import qualified Data.Time.Calendar as Cal
import qualified Data.Time.Format as TimeFmt
import qualified Database.Defaults as Defaults
import Database.Persist.Sql (Single (..), fromSqlKey, rawSql, toSqlKey)
import Handler.Api.Admin (formatAddressSummary)
import Handler.Api.Choices (lockedSite)
import Handler.Api.HistoryRange (historyRange, utcBounds)
import Handler.Api.Types
import Import

-- Validate selected references inside the same transaction as their mutation.
validateReference :: Text -> Maybe Int64 -> ReaderT SqlBackend Handler ()
validateReference _ Nothing = pure ()
validateReference table (Just key) = do
    rows <-
        rawSql ("select id from " <> table <> " where id=? for share") [toPersistValue key] ::
            DB [Single Int64]
    when (null rows)
        $ lift
        $ sendStatusJSON status400
        $ object ["errors" .= (["The selected reference no longer exists."] :: [Text])]

validateMember :: [Text] -> Text -> UserId -> ReaderT SqlBackend Handler ()
validateMember allowed message uid = do
    codes <-
        rawSql
            "select r.code from \"user\" u join current_membership cm on cm.user_id=u.id join membership m on m.id=cm.id and m.revoked_at is not distinct from cm.revoked_at join role r on r.id=m.role_id where u.id=? and u.is_active for share of u,m,r"
            [toPersistValue uid] ::
            DB [Single Text]
    unless (any (\(Single code) -> code `elem` allowed) codes) $ lift $ invalidArgs [message]

validateStaff :: Maybe Int64 -> ReaderT SqlBackend Handler ()
validateStaff = mapM_ (validateMember Defaults.staffRoleCodes "Choose an active staff assignee" . toSqlKey)

validateCustomer :: UserId -> ReaderT SqlBackend Handler ()
validateCustomer = validateMember [Defaults.customerRoleCode] "Choose an active customer"

validateSite :: Maybe Int64 -> Int64 -> ReaderT SqlBackend Handler ()
validateSite company sid = do
    site <- lockedSite (toSqlKey sid)
    unless
        (any (\s -> siteLocationIsActive s && all ((== siteLocationCompanyId s) . toSqlKey) company) site)
        $ lift
        $ invalidArgs ["Choose an active site belonging to the selected company"]

defaultPageSize, maximumPageSize :: Int
defaultPageSize = 20
maximumPageSize = 100

getApiTicketsR :: Handler Value
getApiTicketsR = do
    ctx <- requireAnyPermission [Perm.viewAllTickets, Perm.viewOwnTickets]
    let canViewAll = hasPerm Perm.viewAllTickets ctx
        effectiveUid = fromSqlKey (entityKey (acEffective ctx))

    mTicketIdTxt <- lookupTrimParam "ticketId"
    mSubject <- lookupTrimParam "subject"
    mBody <- lookupTrimParam "body"
    mStatusTxt <- lookupTrimParam "statusId"
    mPriorityTxt <- lookupTrimParam "priorityId"
    mInboxTxt <- lookupTrimParam "inboxId"
    mSiteTxt <- lookupTrimParam "siteLocationId"
    mCompanyTxt <- lookupTrimParam "companyId"
    mDateTxt <- lookupTrimParam "date"
    mIncludeAll <- lookupTrimParam "includeAllThreads"
    mPageTxt <- lookupTrimParam "page"
    mPerPageTxt <- lookupTrimParam "perPage"

    mTicketId <- parseOptionalInt64 "ticketId" mTicketIdTxt
    mStatusId <- parseOptionalInt64 "statusId" mStatusTxt
    mPriorityId <- parseOptionalInt64 "priorityId" mPriorityTxt
    mInboxId <- parseOptionalInt64 "inboxId" mInboxTxt
    mSiteId <- parseOptionalInt64 "siteLocationId" mSiteTxt
    mCompanyId <- parseOptionalInt64 "companyId" mCompanyTxt
    mDate <- parseOptionalDay "date" mDateTxt

    let includeAll = canViewAll && maybe False (\v -> T.toLower v `elem` ["true", "1", "yes"]) mIncludeAll
        mForcedReq = if canViewAll then Nothing else Just effectiveUid
        hideNotes = not canViewAll
        page = max 1 (fromMaybe 1 (mPageTxt >>= readMay))
        perPage = min maximumPageSize $ max 1 (fromMaybe defaultPageSize (mPerPageTxt >>= readMay))
        offsetVal = (page - 1) * perPage

        (whereClauses, params) =
            buildTicketWhere
                mForcedReq
                mTicketId
                mSubject
                mBody
                mStatusId
                mPriorityId
                mInboxId
                mSiteId
                mCompanyId
                mDate
                includeAll
                hideNotes

        whereSql =
            if null whereClauses
                then ""
                else " WHERE " <> T.intercalate " AND " whereClauses

        countSql = "SELECT COUNT(*)::int FROM ticket t" <> whereSql
        idsSql =
            "SELECT t.id FROM ticket t"
                <> whereSql
                <> " ORDER BY t.created_at DESC, t.id DESC LIMIT ? OFFSET ?"

    (totalCount, summaries) <- runDB $ do
        countRows <- rawSql countSql params :: DB [Single Int]
        let cnt = case countRows of
                (Single n : _) -> n
                [] -> 0
        idRows <-
            rawSql
                idsSql
                (params ++ [PersistInt64 (fromIntegral perPage), PersistInt64 (fromIntegral offsetVal)]) ::
                DB [Single TicketId]
        let tids = map unSingle idRows
        items <- loadTicketSummaries tids
        return (cnt, items)

    returnJson
        PaginatedTicketsDto
            { ptCount = totalCount
            , ptPage = page
            , ptPerPage = perPage
            , ptItems = summaries
            }

postApiTicketsR :: Handler Value
postApiTicketsR = do
    ctx <- requirePermission Perm.createTickets
    let canManage = hasPerm Perm.manageTickets ctx
        effectiveUid = entityKey (acEffective ctx)

    req <- requireCheckJsonBody :: Handler CreateTicketReq
    let subjectClean = T.strip (ctrSubject req)
    when (T.null subjectClean)
        $ sendStatusJSON status400
        $ object
            ["errors" .= (["Ticket subject is required."] :: [Text])]

    now <- liftIO getCurrentTime
    let createdTime = if canManage then fromMaybe now (ctrCreatedAt req) else now

    detail <- runDB $ do
        ensureCurrentGrants ctx
        mapM_
            (uncurry validateReference)
            [ ("ticket_status", if canManage then ctrStatusId req else Nothing)
            , ("ticket_priority", ctrPriorityId req)
            , ("ticket_type", ctrTypeId req)
            , ("ticket_source", ctrSourceId req)
            , ("inbox", ctrInboxId req)
            , ("company", ctrCompanyId req)
            ]
        validateStaff (if canManage then ctrAssignedToId req else Nothing)
        mapM_ (validateSite (ctrCompanyId req)) (ctrSiteLocationId req)
        when canManage $ mapM_ (validateCustomer . toSqlKey) (ctrRequesterId req)
        resolvedRequesterId <-
            if not canManage
                then return (Just effectiveUid)
                else case ctrRequesterId req of
                    Just rid -> return $ Just (toSqlKey rid)
                    Nothing ->
                        let cEmail = fmap T.toLower (nonEmptyTrim (ctrCustomerEmail req))
                            cFirst = nonEmptyTrim (ctrCustomerFirstName req)
                            cLast = nonEmptyTrim (ctrCustomerLastName req)
                         in case cEmail of
                                Just em -> do
                                    mExisting <- getBy (UniqueUserEmail em)
                                    case mExisting of
                                        Just (Entity uid _) -> validateCustomer uid >> return (Just uid)
                                        Nothing -> do
                                            mCustRole <- getBy (UniqueRoleCode Defaults.customerRoleCode)
                                            case mCustRole of
                                                Nothing -> return (Just effectiveUid)
                                                Just (Entity custRid _) ->
                                                    Just
                                                        <$> insertAccount
                                                            [custRid]
                                                            User
                                                                { userIdent = em
                                                                , userEmail = em
                                                                , userFirstName = fromMaybe "Customer" cFirst
                                                                , userLastName = fromMaybe "" cLast
                                                                , userJobTitle = Nothing
                                                                , userPhone = Nothing
                                                                , userMobile = Nothing
                                                                , userPassword = Nothing
                                                                , userCompanyId = toSqlKey <$> ctrCompanyId req
                                                                , userAddressId = Nothing
                                                                , userIsActive = True
                                                                , userCreatedAt = now
                                                                , userUpdatedAt = now
                                                                }
                                Nothing -> return (Just effectiveUid)

        resolvedSiteId <- case ctrSiteLocationId req of
            Just sid -> return $ Just (toSqlKey sid)
            Nothing -> case resolvedRequesterId of
                Nothing -> return Nothing
                Just rUid -> do
                    mLink <-
                        selectFirst
                            [UserSiteLocationUserId ==. rUid]
                            [Desc UserSiteLocationIsPrimary, Asc UserSiteLocationId]
                    case fmap (userSiteLocationSiteLocationId . entityVal) mLink of
                        Nothing -> return Nothing
                        Just sid -> do
                            site <- lockedSite sid
                            return
                                $ if any
                                    (\s -> siteLocationIsActive s && all ((== siteLocationCompanyId s) . toSqlKey) (ctrCompanyId req))
                                    site
                                    then Just sid
                                    else Nothing

        resolvedStatusId <- case (if canManage then ctrStatusId req else Nothing) of
            Just sid -> return $ Just (toSqlKey sid)
            Nothing -> fmap entityKey <$> getBy (UniqueTicketStatusCode Defaults.statusCode)

        resolvedPriorityId <- case ctrPriorityId req of
            Just pid -> return $ Just (toSqlKey pid)
            Nothing -> fmap entityKey <$> getBy (UniqueTicketPriorityName Defaults.priorityName)

        resolvedInboxId <- case ctrInboxId req of
            Just iid -> return $ Just (toSqlKey iid)
            Nothing -> fmap entityKey <$> getBy (UniqueInboxName Defaults.inboxName)

        resolvedTypeId <- case ctrTypeId req of
            Just tid -> return $ Just (toSqlKey tid)
            Nothing -> fmap entityKey <$> getBy (UniqueTicketTypeName Defaults.ticketTypeName)

        resolvedSourceId <- case ctrSourceId req of
            Just sid -> return $ Just (toSqlKey sid)
            Nothing -> fmap entityKey <$> getBy (UniqueTicketSourceName Defaults.sourceName)

        let assignedId = if canManage then toSqlKey <$> ctrAssignedToId req else Nothing
            respMins = if canManage then ctrResponseTimeMins req else Nothing
            resolMins = if canManage then ctrResolutionTimeMins req else Nothing

        ticketId <-
            insert
                Ticket
                    { ticketSubject = subjectClean
                    , ticketRequesterId = resolvedRequesterId
                    , ticketAssignedToId = assignedId
                    , ticketSiteLocationId = resolvedSiteId
                    , ticketInboxId = resolvedInboxId
                    , ticketPriorityRef = resolvedPriorityId
                    , ticketSourceRef = resolvedSourceId
                    , ticketStatusRef = resolvedStatusId
                    , ticketTypeRef = resolvedTypeId
                    , ticketMergedToTicketId = Nothing
                    , ticketSpamScore = Nothing
                    , ticketResponseTimeMins = respMins
                    , ticketResolutionTimeMins = resolMins
                    , ticketCreatedAt = createdTime
                    , ticketUpdatedAt = createdTime
                    }

        let cleanTags = ordNub $ filter (not . T.null) $ map T.strip (ctrTags req)
        forM_ cleanTags $ \tg ->
            void $ insertBy (TicketTag ticketId tg)

        case nonEmptyTrim (ctrBody req) of
            Nothing -> return ()
            Just bodyTxt -> do
                msgTypeId <- fmap entityKey <$> getBy (UniqueThreadTypeName Defaults.messageThread)
                authors <- loadRoles (fromMaybe effectiveUid resolvedRequesterId)
                memberships <- loadActiveMemberships (fromMaybe effectiveUid resolvedRequesterId)
                let evidence =
                        ticketAuthor False authors >>= \role -> entityKey <$> find ((== role) . membershipRoleId . entityVal) memberships
                recorded <- liftIO getCurrentTime
                threadId <-
                    insert
                        TicketThread
                            { ticketThreadTicketId = ticketId
                            , ticketThreadBody = bodyTxt
                            , ticketThreadThreadTypeId = msgTypeId
                            , ticketThreadStatusId = resolvedStatusId
                            , ticketThreadAssignedToId = assignedId
                            , ticketThreadCreatedByUserId = resolvedRequesterId <|> Just effectiveUid
                            , ticketThreadAuthorRole = Nothing
                            , ticketThreadAuthorMembership = evidence
                            , ticketThreadCreatedAt = recorded
                            , ticketThreadUpdatedAt = recorded
                            }
                insertAttachments threadId (ctrAttachments req)

        loadTicketDetail canManage ticketId

    case detail of
        Nothing ->
            sendStatusJSON status404 $ object ["errors" .= (["Ticket not found after creation."] :: [Text])]
        Just dto -> sendStatusJSON status201 $ object ["data" .= dto]

getApiTicketR :: TicketId -> Handler Value
getApiTicketR ticketId = do
    ctx <- requireAnyPermission [Perm.viewAllTickets, Perm.viewOwnTickets]
    let canViewAll = hasPerm Perm.viewAllTickets ctx
        effectiveUid = entityKey (acEffective ctx)

    mTicket <- runDB $ get ticketId
    case mTicket of
        Nothing -> sendStatusJSON status404 $ object ["errors" .= (["Ticket not found."] :: [Text])]
        Just t -> do
            when (not canViewAll && ticketRequesterId t /= Just effectiveUid)
                $ sendStatusJSON status403
                $ object
                    ["errors" .= (["Forbidden: you can only view your own tickets."] :: [Text])]
            (start, end) <- utcBounds <$> historyRange
            mDetail <- runDB $ loadTicketDetailBetween (start, end) canViewAll ticketId
            case mDetail of
                Nothing -> sendStatusJSON status404 $ object ["errors" .= (["Ticket not found."] :: [Text])]
                Just dto -> returnJson $ object ["data" .= dto]

patchApiTicketR :: TicketId -> Handler Value
patchApiTicketR ticketId = do
    ctx <- requirePermission Perm.manageTickets
    req <- requireCheckJsonBody :: Handler UpdateTicketReq
    now <- liftIO getCurrentTime

    mDetail <- runDB $ do
        ensureCurrentGrants ctx
        mapM_
            (uncurry validateReference)
            [ ("ticket_status", utrStatusId req)
            , ("ticket_priority", utrPriorityId req)
            , ("ticket_type", utrTypeId req)
            , ("ticket_source", utrSourceId req)
            , ("inbox", utrInboxId req)
            ]
        validateStaff (join $ utrAssignedToId req)
        mapM_ (validateSite Nothing) (join $ utrSiteLocationId req)
        mExisting <- get ticketId
        case mExisting of
            Nothing -> return Nothing
            Just existing -> do
                let updates =
                        catMaybes
                            [ (TicketSubject =.) <$> nonEmptyTrim (utrSubject req)
                            , (\mSid -> TicketSiteLocationId =. (toSqlKey <$> mSid)) <$> utrSiteLocationId req
                            , (\sid -> TicketStatusRef =. Just (toSqlKey sid)) <$> utrStatusId req
                            , (\pid -> TicketPriorityRef =. Just (toSqlKey pid)) <$> utrPriorityId req
                            , (\tid -> TicketTypeRef =. Just (toSqlKey tid)) <$> utrTypeId req
                            , (\sid -> TicketSourceRef =. Just (toSqlKey sid)) <$> utrSourceId req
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

                case utrStatusId req of
                    Just newSid | Just (toSqlKey newSid) /= ticketStatusRef existing -> do
                        mNewStatus <- get (toSqlKey newSid :: TicketStatusId)
                        evTypeId <- fmap entityKey <$> getBy (UniqueThreadTypeName Defaults.eventThread)
                        memberships <- loadActiveMemberships (entityKey (acEffective ctx))
                        let evidence =
                                ticketAuthor True (acRole ctx) >>= \role -> entityKey <$> find ((== role) . membershipRoleId . entityVal) memberships
                            statusLabel = maybe "updated" ticketStatusName mNewStatus
                        recorded <- liftIO getCurrentTime
                        void
                            $ insert
                                TicketThread
                                    { ticketThreadTicketId = ticketId
                                    , ticketThreadBody = "Status changed to " <> statusLabel
                                    , ticketThreadThreadTypeId = evTypeId
                                    , ticketThreadStatusId = Just (toSqlKey newSid)
                                    , ticketThreadAssignedToId = ticketAssignedToId existing
                                    , ticketThreadCreatedByUserId = Just (entityKey (acEffective ctx))
                                    , ticketThreadAuthorRole = Nothing
                                    , ticketThreadAuthorMembership = evidence
                                    , ticketThreadCreatedAt = recorded
                                    , ticketThreadUpdatedAt = recorded
                                    }
                    _ -> return ()

                loadTicketDetail True ticketId

    case mDetail of
        Nothing -> sendStatusJSON status404 $ object ["errors" .= (["Ticket not found."] :: [Text])]
        Just dto -> returnJson $ object ["data" .= dto]

deleteApiTicketR :: TicketId -> Handler Value
deleteApiTicketR ticketId = do
    ctx <- requirePermission Perm.manageTickets
    existed <- runDB $ do
        ensureCurrentGrants ctx
        mExisting <- get ticketId
        case mExisting of
            Nothing -> return False
            Just _ -> do
                threadEnts <- selectList [TicketThreadTicketId ==. ticketId] []
                let threadIds = map entityKey threadEnts
                unless (null threadIds)
                    $ deleteWhere [ThreadAttachmentThreadId <-. threadIds]
                deleteWhere [TicketThreadTicketId ==. ticketId]
                deleteWhere [TicketTagTicketId ==. ticketId]
                updateWhere [TicketMergedToTicketId ==. Just ticketId] [TicketMergedToTicketId =. Nothing]
                delete ticketId
                return True
    if existed
        then sendStatusJSON status204 (object [])
        else sendStatusJSON status404 $ object ["errors" .= (["Ticket not found."] :: [Text])]

postApiTicketThreadsR :: TicketId -> Handler Value
postApiTicketThreadsR ticketId = do
    ctx <- requireAnyPermission [Perm.manageTickets, Perm.viewOwnTickets]
    let canManage = hasPerm Perm.manageTickets ctx
        effectiveUid = entityKey (acEffective ctx)

    req <- requireCheckJsonBody :: Handler CreateThreadReq
    let cleanBody = T.strip (cthrBody req)
    when (T.null cleanBody)
        $ sendStatusJSON status400
        $ object
            ["errors" .= (["Thread body is required."] :: [Text])]

    mExistingTicket <- runDB $ get ticketId
    case mExistingTicket of
        Nothing -> sendStatusJSON status404 $ object ["errors" .= (["Ticket not found."] :: [Text])]
        Just existingTicket -> do
            when (not canManage && ticketRequesterId existingTicket /= Just effectiveUid)
                $ sendStatusJSON status403
                $ object
                    ["errors" .= (["Forbidden: you can only reply to your own tickets."] :: [Text])]

            now <- liftIO getCurrentTime
            mResult <- runDB $ do
                ensureCurrentGrants ctx
                when canManage $ do
                    validateReference "thread_type" (cthrThreadTypeId req)
                    validateReference "ticket_status" (cthrStatusId req)
                    validateStaff (cthrAssignedToId req)
                resolvedThreadTypeId <-
                    if not canManage
                        then fmap entityKey <$> getBy (UniqueThreadTypeName Defaults.messageThread)
                        else case cthrThreadTypeId req of
                            Just ttid -> return $ Just (toSqlKey ttid)
                            Nothing -> case nonEmptyTrim (cthrThreadTypeName req) of
                                Just ttName -> do
                                    found <- getBy (UniqueThreadTypeName ttName)
                                    case found of
                                        Nothing ->
                                            lift
                                                $ sendStatusJSON status400
                                                $ object ["errors" .= (["The selected thread type does not exist."] :: [Text])]
                                        Just (Entity key _) -> pure (Just key)
                                Nothing -> fmap entityKey <$> getBy (UniqueThreadTypeName Defaults.messageThread)

                let statusKey = if canManage then toSqlKey <$> cthrStatusId req else Nothing
                    assignedKey = if canManage then toSqlKey <$> cthrAssignedToId req else Nothing

                memberships <- loadActiveMemberships effectiveUid
                let evidence =
                        ticketAuthor canManage (acRole ctx) >>= \role -> entityKey <$> find ((== role) . membershipRoleId . entityVal) memberships
                recorded <- liftIO getCurrentTime
                threadId <-
                    insert
                        TicketThread
                            { ticketThreadTicketId = ticketId
                            , ticketThreadBody = cleanBody
                            , ticketThreadThreadTypeId = resolvedThreadTypeId
                            , ticketThreadStatusId = statusKey
                            , ticketThreadAssignedToId = assignedKey
                            , ticketThreadCreatedByUserId = Just effectiveUid
                            , ticketThreadAuthorRole = Nothing
                            , ticketThreadAuthorMembership = evidence
                            , ticketThreadCreatedAt = recorded
                            , ticketThreadUpdatedAt = recorded
                            }
                insertAttachments threadId (cthrAttachments req)

                let ticketUpdates =
                        catMaybes
                            [ (\s -> TicketStatusRef =. Just s) <$> statusKey
                            , (\a -> TicketAssignedToId =. Just a) <$> assignedKey
                            ]
                            ++ [TicketUpdatedAt =. now]
                update ticketId ticketUpdates

                loadSingleThread threadId

            case mResult of
                Nothing -> sendStatusJSON status404 $ object ["errors" .= (["Ticket not found."] :: [Text])]
                Just dto -> sendStatusJSON status201 $ object ["data" .= dto]

-- | Parameterized WHERE clauses for ticket search with customer/site/company filtering.
buildTicketWhere ::
    Maybe Int64 ->
    Maybe Int64 ->
    Maybe Text ->
    Maybe Text ->
    Maybe Int64 ->
    Maybe Int64 ->
    Maybe Int64 ->
    Maybe Int64 ->
    Maybe Int64 ->
    Maybe Cal.Day ->
    Bool ->
    Bool ->
    ([Text], [PersistValue])
buildTicketWhere mForcedReq mTicketId mSubject mBody mStatusId mPriorityId mInboxId mSiteId mCompanyId mDate includeAll hideNotes =
    let parts =
            catMaybes
                [ (\rid -> ("t.requester_id = ?", [PersistInt64 rid])) <$> mForcedReq
                , (\tid -> ("t.id = ?", [PersistInt64 tid])) <$> mTicketId
                , ( \subj ->
                        ( "(to_tsvector('english', coalesce(t.subject, '')) @@ websearch_to_tsquery('english', ?) OR t.subject ILIKE ?)"
                        , [PersistText subj, PersistText ("%" <> subj <> "%")]
                        )
                  )
                    <$> mSubject
                , ( \body ->
                        let visClause =
                                if includeAll
                                    then ""
                                    else " AND COALESCE(tht.is_default_visible, TRUE) = TRUE"
                            (noteClause, noteParams) =
                                if hideNotes
                                    then
                                        ( " AND LOWER(COALESCE(tht.name, ?)) <> ?"
                                        , [PersistText Defaults.messageThread, PersistText (T.toLower Defaults.noteThread)]
                                        )
                                    else ("", [])
                         in ( "EXISTS (SELECT 1 FROM ticket_thread tt LEFT JOIN thread_type tht ON tht.id = tt.thread_type_id WHERE tt.ticket_id = t.id"
                                <> visClause
                                <> noteClause
                                <> " AND (to_tsvector('english', coalesce(tt.body, '')) @@ websearch_to_tsquery('english', ?) OR tt.body ILIKE ?))"
                            , noteParams ++ [PersistText body, PersistText ("%" <> body <> "%")]
                            )
                  )
                    <$> mBody
                , (\sid -> ("t.status_id = ?", [PersistInt64 sid])) <$> mStatusId
                , (\pid -> ("t.priority_id = ?", [PersistInt64 pid])) <$> mPriorityId
                , (\iid -> ("t.inbox_id = ?", [PersistInt64 iid])) <$> mInboxId
                , (\sid -> ("t.site_location_id = ?", [PersistInt64 sid])) <$> mSiteId
                , ( \cid ->
                        ( "EXISTS (SELECT 1 FROM \"user\" u WHERE u.id = t.requester_id AND u.company_id = ?)"
                        , [PersistInt64 cid]
                        )
                  )
                    <$> mCompanyId
                , ( \d ->
                        ( "(t.created_at AT TIME ZONE 'UTC')::date = ?::date"
                        , [PersistDay d]
                        )
                  )
                    <$> mDate
                ]
     in (map fst parts, concatMap snd parts)

insertAttachments :: TicketThreadId -> [CreateAttachmentReq] -> DB ()
insertAttachments threadId atts =
    forM_ atts $ \a ->
        unless (T.null (T.strip (carName a)))
            $ void
            $ insert
                ThreadAttachment
                    { threadAttachmentThreadId = threadId
                    , threadAttachmentName = T.strip (carName a)
                    , threadAttachmentUrl = nonEmptyTrim (carUrl a)
                    , threadAttachmentSize = carSize a
                    }

loadTicketSummaries :: [TicketId] -> DB [TicketSummaryDto]
loadTicketSummaries [] = return []
loadTicketSummaries tids = do
    ticketEnts <- selectList [TicketId <-. tids] []
    let ticketMap = Map.fromList [(entityKey e, entityVal e) | e <- ticketEnts]
        ordered = mapMaybe (\tid -> fmap (\v -> (tid, v)) (Map.lookup tid ticketMap)) tids

    statusMap <- entityMap <$> selectList [] []
    priorityMap <- entityMap <$> selectList [] []
    inboxMap <- entityMap <$> selectList [] []
    siteMap <- entityMap <$> selectList [] []
    addrMap <- entityMap <$> selectList [] []
    compMap <- entityMap <$> selectList [] []

    let userIds = ordNub $ concatMap (\(_, t) -> catMaybes [ticketRequesterId t, ticketAssignedToId t]) ordered
    userMap <- entityMap <$> if null userIds then return [] else selectList [UserId <-. userIds] []

    return
        $ map
            (\(tid, t) -> toSummaryDto statusMap priorityMap inboxMap siteMap addrMap compMap userMap tid t)
            ordered

loadTicketDetail :: Bool -> TicketId -> DB (Maybe TicketDetailDto)
loadTicketDetail = loadTicketDetailBetween (Nothing, Nothing)

loadTicketDetailBetween ::
    (Maybe UTCTime, Maybe UTCTime) -> Bool -> TicketId -> DB (Maybe TicketDetailDto)
loadTicketDetailBetween (start, end) includePrivateThreads tid = do
    mTicket <- get tid
    case mTicket of
        Nothing -> return Nothing
        Just t -> do
            statusMap <- entityMap <$> selectList [] []
            priorityMap <- entityMap <$> selectList [] []
            inboxMap <- entityMap <$> selectList [] []
            typeMap <- entityMap <$> selectList [] []
            sourceMap <- entityMap <$> selectList [] []
            threadTypeMap <- entityMap <$> selectList [] []
            roleMap <- entityMap <$> selectList [] []
            siteMap <- entityMap <$> selectList [] []
            addrMap <- entityMap <$> selectList [] []
            compMap <- entityMap <$> selectList [] []

            tagEnts <- selectList [TicketTagTicketId ==. tid] [Asc TicketTagTag]
            threadEnts <-
                selectList
                    ( [TicketThreadTicketId ==. tid]
                        ++ maybe [] (\bound -> [TicketThreadCreatedAt >=. bound]) start
                        ++ maybe [] (\bound -> [TicketThreadCreatedAt <. bound]) end
                    )
                    [Asc TicketThreadCreatedAt, Asc TicketThreadId]

            let threadIds = map entityKey threadEnts
            attEnts <-
                if null threadIds
                    then return []
                    else selectList [ThreadAttachmentThreadId <-. threadIds] [Asc ThreadAttachmentId]

            let attMap =
                    Map.fromListWith
                        (++)
                        [ ( threadAttachmentThreadId v
                          ,
                              [ TicketAttachmentDto
                                    (fromSqlKey k)
                                    (threadAttachmentName v)
                                    (threadAttachmentUrl v)
                                    (threadAttachmentSize v)
                              ]
                          )
                        | Entity k v <- attEnts
                        ]

            let userIds =
                    ordNub
                        $ catMaybes
                            ( [ticketRequesterId t, ticketAssignedToId t]
                                ++ map (ticketThreadCreatedByUserId . entityVal) threadEnts
                                ++ map (ticketThreadAssignedToId . entityVal) threadEnts
                            )

            userMap <- entityMap <$> if null userIds then return [] else selectList [UserId <-. userIds] []

            membershipRoles <-
                entityMap
                    <$> selectList [MembershipId <-. mapMaybe (ticketThreadAuthorMembership . entityVal) threadEnts] []
            let summary = toSummaryDto statusMap priorityMap inboxMap siteMap addrMap compMap userMap tid t
                coreDto =
                    TicketDetailCoreDto
                        { tdcSummary = summary
                        , tdcMergedToTicketId = fromSqlKey <$> ticketMergedToTicketId t
                        , tdcTypeId = fromSqlKey <$> ticketTypeRef t
                        , tdcTypeName = fmap ticketTypeName (ticketTypeRef t >>= (`Map.lookup` typeMap))
                        , tdcSourceId = fromSqlKey <$> ticketSourceRef t
                        , tdcSourceName = fmap ticketSourceName (ticketSourceRef t >>= (`Map.lookup` sourceMap))
                        , tdcResponseTimeMins = ticketResponseTimeMins t
                        , tdcResolutionTimeMins = ticketResolutionTimeMins t
                        }
                allThreadDtos = map (toThreadDto threadTypeMap statusMap roleMap membershipRoles userMap attMap) threadEnts
                visibleDtos =
                    if includePrivateThreads
                        then allThreadDtos
                        else
                            filter
                                (\th -> ttIsDefaultVisible th && T.toLower (ttThreadTypeName th) /= T.toLower Defaults.noteThread)
                                allThreadDtos

            return
                $ Just
                    TicketDetailDto
                        { tdTicket = coreDto
                        , tdTags = map (ticketTagTag . entityVal) tagEnts
                        , tdThreads = visibleDtos
                        }

loadSingleThread :: TicketThreadId -> DB (Maybe TicketThreadDto)
loadSingleThread thId = do
    mThread <- get thId
    case mThread of
        Nothing -> return Nothing
        Just th -> do
            statusMap <- entityMap <$> selectList [] []
            threadTypeMap <- entityMap <$> selectList [] []
            roleMap <- entityMap <$> selectList [] []
            attEnts <- selectList [ThreadAttachmentThreadId ==. thId] [Asc ThreadAttachmentId]
            let attMap =
                    Map.singleton
                        thId
                        [ TicketAttachmentDto
                            (fromSqlKey k)
                            (threadAttachmentName v)
                            (threadAttachmentUrl v)
                            (threadAttachmentSize v)
                        | Entity k v <- attEnts
                        ]
            let uIds = catMaybes [ticketThreadCreatedByUserId th, ticketThreadAssignedToId th]
            userMap <- entityMap <$> if null uIds then return [] else selectList [UserId <-. uIds] []
            membershipRoles <-
                entityMap <$> selectList [MembershipId <-. maybeToList (ticketThreadAuthorMembership th)] []
            return
                $ Just
                $ toThreadDto threadTypeMap statusMap roleMap membershipRoles userMap attMap (Entity thId th)

toSummaryDto ::
    Map TicketStatusId TicketStatus ->
    Map TicketPriorityId TicketPriority ->
    Map InboxId Inbox ->
    Map SiteLocationId SiteLocation ->
    Map AddressId Address ->
    Map CompanyId Company ->
    Map UserId User ->
    TicketId ->
    Ticket ->
    TicketSummaryDto
toSummaryDto statusMap priorityMap inboxMap siteMap addrMap compMap userMap tid t =
    let mReq = ticketRequesterId t >>= (`Map.lookup` userMap)
        mAgent = ticketAssignedToId t >>= (`Map.lookup` userMap)
        mStatus = ticketStatusRef t >>= (`Map.lookup` statusMap)
        mPrio = ticketPriorityRef t >>= (`Map.lookup` priorityMap)
        mInbox = ticketInboxId t >>= (`Map.lookup` inboxMap)
        mSite = ticketSiteLocationId t >>= (`Map.lookup` siteMap)
        mSiteAddr = mSite >>= siteLocationAddressId >>= (`Map.lookup` addrMap)
        mCompId = (mReq >>= userCompanyId) <|> fmap siteLocationCompanyId mSite
        mComp = mCompId >>= (`Map.lookup` compMap)
     in TicketSummaryDto
            { tsId = fromSqlKey tid
            , tsSubject = ticketSubject t
            , tsCreatedAt = ticketCreatedAt t
            , tsUpdatedAt = ticketUpdatedAt t
            , tsRequesterId = fromSqlKey <$> ticketRequesterId t
            , tsCustomerName = formatFullName <$> mReq
            , tsCustomerEmail = userEmail <$> mReq
            , tsCompanyId = fromSqlKey <$> mCompId
            , tsCompanyName = companyName <$> mComp
            , tsSiteLocationId = fromSqlKey <$> ticketSiteLocationId t
            , tsSiteLocationCode = siteLocationCode <$> mSite
            , tsSiteLocationName = siteLocationName <$> mSite
            , tsSiteAddressSummary = formatAddressSummary <$> mSiteAddr
            , tsAssignedToId = fromSqlKey <$> ticketAssignedToId t
            , tsAssignedToName = formatFullName <$> mAgent
            , tsStatusId = fromSqlKey <$> ticketStatusRef t
            , tsStatusCode = ticketStatusCode <$> mStatus
            , tsStatusName = ticketStatusName <$> mStatus
            , tsStatusColor = ticketStatusColor <$> mStatus
            , tsPriorityId = fromSqlKey <$> ticketPriorityRef t
            , tsPriorityName = ticketPriorityName <$> mPrio
            , tsPriorityColor = ticketPriorityColor <$> mPrio
            , tsInboxId = fromSqlKey <$> ticketInboxId t
            , tsInboxName = inboxName <$> mInbox
            }

toThreadDto ::
    Map ThreadTypeId ThreadType ->
    Map TicketStatusId TicketStatus ->
    Map RoleId Role ->
    Map MembershipId Membership ->
    Map UserId User ->
    Map TicketThreadId [TicketAttachmentDto] ->
    Entity TicketThread ->
    TicketThreadDto
toThreadDto threadTypeMap statusMap roleMap membershipRoles userMap attMap (Entity k th) =
    let mTt = ticketThreadThreadTypeId th >>= (`Map.lookup` threadTypeMap)
        ttName = maybe Defaults.messageThread threadTypeName mTt
        isVis = maybe True threadTypeIsDefaultVisible mTt
        mUser = ticketThreadCreatedByUserId th >>= (`Map.lookup` userMap)
        (aType, aName, aEmail, aRole) = case (mUser, isVis) of
            (Just u, _) ->
                let mR =
                        ( ticketThreadAuthorRole th
                            <|> (ticketThreadAuthorMembership th >>= fmap membershipRoleId . (`Map.lookup` membershipRoles))
                        )
                            >>= (\rid -> Map.lookup rid roleMap)
                    rCode = fmap roleCode mR
                    rName = fmap roleName mR
                    kind = case rCode of
                        Nothing -> "unknown"
                        Just code | code == Defaults.customerRoleCode -> "customer"
                        _ -> "agent"
                 in (kind, formatFullName u, Just (userEmail u), if kind == "agent" then rName else Nothing)
            (Nothing, False) -> ("system", "System", Nothing, Nothing)
            _ -> ("unknown", "System", Nothing, Nothing)
        mStName = fmap ticketStatusName (ticketThreadStatusId th >>= (`Map.lookup` statusMap))
        mAsName = fmap formatFullName (ticketThreadAssignedToId th >>= (`Map.lookup` userMap))
     in TicketThreadDto
            { ttId = fromSqlKey k
            , ttThreadTypeId = fromSqlKey <$> ticketThreadThreadTypeId th
            , ttThreadTypeName = ttName
            , ttIsDefaultVisible = isVis
            , ttAuthorType = aType
            , ttAuthorName = aName
            , ttAuthorEmail = aEmail
            , ttAuthorRole = aRole
            , ttBody = ticketThreadBody th
            , ttCreatedAt = ticketThreadCreatedAt th
            , ttUpdatedAt = ticketThreadUpdatedAt th
            , ttStatusName = mStName
            , ttAssignedToName = mAsName
            , ttAttachments = fromMaybe [] (Map.lookup k attMap)
            }

entityMap :: (Ord (Key a)) => [Entity a] -> Map (Key a) a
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
        Just n -> return (Just n)
        Nothing ->
            sendStatusJSON status400
                $ object
                    ["errors" .= ([field <> " must be a valid integer."] :: [Text])]

parseOptionalDay :: Text -> Maybe Text -> Handler (Maybe Cal.Day)
parseOptionalDay _ Nothing = return Nothing
parseOptionalDay field (Just txt) =
    case TimeFmt.parseTimeM True TimeFmt.defaultTimeLocale "%Y-%m-%d" (unpack txt) of
        Just d -> return (Just d)
        Nothing ->
            sendStatusJSON status400
                $ object
                    ["errors" .= ([field <> " must be formatted as YYYY-MM-DD."] :: [Text])]

-- Keep the capacity used for this message even when a membership changes.
ticketAuthor :: Bool -> [Entity Role] -> Maybe RoleId
ticketAuthor staff roles =
    let eligible role =
            if staff
                then roleCode role `elem` Defaults.staffRoleCodes
                else roleCode role == Defaults.customerRoleCode
     in entityKey <$> (find (eligible . entityVal) roles <|> headMay roles)
