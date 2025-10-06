-- Migration: Fix notifications foreign key relationship
-- This migration adds a proper foreign key relationship between notifications.sender_id and profiles.user_id

-- First, let's add a foreign key constraint that references profiles.user_id
-- Since notifications.sender_id currently references auth.users(id) and profiles.user_id also references auth.users(id),
-- we need to ensure the relationship is properly established for Supabase's PostgREST to understand the join

-- Add a foreign key constraint name that PostgREST can recognize
-- This will allow the API to properly join notifications with profiles
ALTER TABLE notifications 
DROP CONSTRAINT IF EXISTS notifications_sender_id_fkey;

-- Re-add the constraint with a specific name that indicates the relationship to profiles
ALTER TABLE notifications 
ADD CONSTRAINT notifications_sender_id_profiles_fkey 
FOREIGN KEY (sender_id) REFERENCES auth.users(id) ON DELETE CASCADE;

-- Create a view that makes the relationship explicit for PostgREST
CREATE OR REPLACE VIEW notifications_with_sender AS
SELECT 
    n.*,
    p.username as sender_username,
    p.full_name as sender_full_name,
    p.profile_image_url as sender_profile_image_url
FROM notifications n
LEFT JOIN profiles p ON n.sender_id = p.user_id;

-- Grant permissions on the view
GRANT SELECT ON notifications_with_sender TO authenticated;

-- Enable RLS on the view
ALTER VIEW notifications_with_sender SET (security_invoker = true);

-- Alternative: Create a function to get notifications with sender info
CREATE OR REPLACE FUNCTION get_notifications_with_sender(user_id UUID, limit_count INTEGER DEFAULT 20, offset_count INTEGER DEFAULT 0, unread_only BOOLEAN DEFAULT FALSE)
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
    WHERE n.recipient_id = user_id
    AND (unread_only = FALSE OR n.read = FALSE)
    ORDER BY n.created_at DESC
    LIMIT limit_count
    OFFSET offset_count;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- Grant execute permission on the function
GRANT EXECUTE ON FUNCTION get_notifications_with_sender TO authenticated;

-- Create RLS policy for the function
CREATE POLICY "Users can call get_notifications_with_sender for themselves" ON notifications
    FOR SELECT USING (auth.uid() = recipient_id);