-- Migration: Fix notifications function parameter to avoid ambiguous column reference
-- This migration creates a new version of the function with proper parameter naming

-- Drop existing function overloads to avoid conflicts
DROP FUNCTION IF EXISTS get_notifications_with_sender(UUID, INTEGER, INTEGER, BOOLEAN);
DROP FUNCTION IF EXISTS get_notifications_with_sender(UUID, INTEGER, INTEGER);
DROP FUNCTION IF EXISTS get_notifications_with_sender(UUID, INTEGER);
DROP FUNCTION IF EXISTS get_notifications_with_sender(UUID);

-- Create the updated function with target_user_id parameter to avoid ambiguity
CREATE OR REPLACE FUNCTION get_notifications_with_sender(
    target_user_id UUID, 
    limit_count INTEGER DEFAULT 20, 
    offset_count INTEGER DEFAULT 0, 
    unread_only BOOLEAN DEFAULT FALSE
)
RETURNS TABLE (
    id UUID,
    recipient_id UUID,
    sender_id UUID,
    type VARCHAR(50),
    title VARCHAR(255),
    message TEXT,
    data JSONB,
    read BOOLEAN,
    created_at TIMESTAMP WITH TIME ZONE,
    updated_at TIMESTAMP WITH TIME ZONE,
    sender_username VARCHAR(50),
    sender_full_name VARCHAR(255),
    sender_profile_image_url TEXT
) AS $$
BEGIN
    RETURN QUERY
    SELECT 
        n.id,
        n.recipient_id,
        n.sender_id,
        n.type,
        n.title,
        n.message,
        n.data,
        n.read,
        n.created_at,
        n.updated_at,
        p.username,
        p.full_name,
        p.profile_image_url
    FROM notifications n
    LEFT JOIN profiles p ON n.sender_id = p.user_id
    WHERE n.recipient_id = target_user_id
    AND (unread_only = FALSE OR n.read = FALSE)
    ORDER BY n.created_at DESC
    LIMIT limit_count
    OFFSET offset_count;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Grant execute permission on the function
GRANT EXECUTE ON FUNCTION get_notifications_with_sender TO authenticated;

-- Ensure the RLS policy exists (this will not error if it already exists)
DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_policies 
        WHERE schemaname = 'public' 
        AND tablename = 'notifications' 
        AND policyname = 'Users can call get_notifications_with_sender for themselves'
    ) THEN
        EXECUTE 'CREATE POLICY "Users can call get_notifications_with_sender for themselves" ON notifications FOR SELECT USING (auth.uid() = recipient_id)';
    END IF;
END $$;